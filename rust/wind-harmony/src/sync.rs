//! 数据同步的投影：[`wind_mobile::sync::MobileSync`] 的薄包装。
//!
//! 同步逻辑（加密、后端、冲突、设备名册）全在主仓；这里只把 JSON 字符串进出的门面暴露给 ArkTS。
//! 状态目录必须与构造 [`crate::WindCore`] 的 `local_root` 同一个：核心的本地目录
//! 就是桌面语义里的 `%LOCALAPPDATA%/WindInput`，同步的设置、状态与机密放其下 `sync/`。
//!
//! 错误一律 `Err(String)`（门面给的中文原文，可直接展示），napi 层转成 JS 异常。
//!
//! 局域网剪贴板与互传：门面的 [`ClipSink`] 回调发生在同步线程上，这里摊平成 [`ClipEvent`] 一条通道送到
//! ArkTS 线程。写系统剪贴板、插入图片两种回调要结果：事件带应答号，同步线程等 ArkTS 侧 [`SyncHandle::clip_reply`]。

use std::collections::HashMap;
use std::os::fd::IntoRawFd;
use std::path::Path;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{self, Sender};
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[cfg(target_env = "ohos")]
use napi_derive_ohos::napi as napi_attr;
use wind_mobile::sync::{ClipSink, DeviceHint, MobileSync, ShareResult as Res, ShareWhat};

use crate::WindCore;

/// 等 ArkTS 侧应答写剪贴板 / 插入图片的上限：输入法线程卡住时宁可报失败，不让同步线程一直等。
const REPLY_TIMEOUT: Duration = Duration::from_secs(3);

/// [`ClipEvent::kind`]：收到一条文本（id、from、text，flag = 该不该提示）
pub const CLIP_RECEIVED: u32 = 0;
/// 写系统剪贴板（ask、text），要应答
pub const CLIP_WRITE_TEXT: u32 = 1;
/// 图片预告（id、from、size、data = 缩略图 PNG，flag = 该不该提示）
pub const CLIP_IMAGE_OFFERED: u32 = 2;
/// 点选的图片取回来了（ask、data = PNG），要应答
pub const CLIP_WRITE_IMAGE: u32 = 3;
/// 一句提示（text）
pub const CLIP_NOTICE: u32 = 4;
/// 互传收妥（id、from、name、size、code = 0 文件 1 图片 2 文本、text = 落地路径，flag = 已写进剪贴板）
pub const CLIP_TRANSFER_DONE: u32 = 5;
/// 互传没收成（from、text = 原因）
pub const CLIP_TRANSFER_FAILED: u32 = 6;
/// 有文件待确认（id、from、name、size、expires_at_ms，flag = 可执行类，须加警示）
pub const CLIP_TRANSFER_PENDING: u32 = 7;
/// 传输进度（id、done、size = 总字节数、outgoing）
pub const CLIP_TRANSFER_PROGRESS: u32 = 8;
/// 传输状态（id、code = 0 待确认 1 进行中 2 完成 3 拒绝 4 取消 5 失败、text = 原因、name、size、from = 对端、outgoing）
pub const CLIP_TRANSFER_STATE: u32 = 9;

/// 局域网剪贴板与互传的一条事件，只填 `kind` 对应的字段（见各 `CLIP_*`）。
#[derive(Debug, Clone, Default, PartialEq)]
pub struct ClipEvent {
    pub kind: u32,
    pub id: String,
    pub from: String,
    pub text: String,
    pub name: String,
    pub size: f64,
    pub done: f64,
    pub expires_at_ms: f64,
    pub code: u32,
    pub flag: bool,
    pub outgoing: bool,
    /// 要应答的事件的应答号；不用应答为 0
    pub ask: u32,
    pub data: Vec<u8>,
}

/// 事件出口（同步线程上调用，实现方自行切线程、不得阻塞）。
pub trait ClipListener: Send + Sync {
    fn on_event(&self, ev: ClipEvent);
}

/// 等 ArkTS 应答的那些事件。
#[derive(Default)]
struct Asks {
    next: AtomicU32,
    waiting: Mutex<HashMap<u32, Sender<bool>>>,
}

impl Asks {
    fn lock(&self) -> std::sync::MutexGuard<'_, HashMap<u32, Sender<bool>>> {
        self.waiting.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// 发出 `ev` 并等应答；超时算失败，迟到的应答丢弃
    fn ask(&self, listener: &dyn ClipListener, mut ev: ClipEvent, timeout: Duration) -> bool {
        let id = self
            .next
            .fetch_add(1, Ordering::Relaxed)
            .wrapping_add(1)
            .max(1);
        let (tx, rx) = mpsc::channel();
        self.lock().insert(id, tx);
        ev.ask = id;
        listener.on_event(ev);
        let ok = rx.recv_timeout(timeout).unwrap_or(false);
        self.lock().remove(&id);
        ok
    }

    fn reply(&self, id: u32, ok: bool) {
        if let Some(tx) = self.lock().remove(&id) {
            let _ = tx.send(ok);
        }
    }
}

struct EventSink {
    listener: Arc<dyn ClipListener>,
    asks: Arc<Asks>,
}

impl ClipSink for EventSink {
    fn received(&self, id: &str, from_name: &str, text: &str, notify: bool) {
        self.listener.on_event(ClipEvent {
            kind: CLIP_RECEIVED,
            id: id.into(),
            from: from_name.into(),
            text: text.into(),
            flag: notify,
            ..Default::default()
        });
    }

    fn write_clipboard(&self, text: &str) -> Result<(), String> {
        let ev = ClipEvent {
            kind: CLIP_WRITE_TEXT,
            text: text.into(),
            ..Default::default()
        };
        if self.asks.ask(&*self.listener, ev, REPLY_TIMEOUT) {
            Ok(())
        } else {
            Err("系统剪贴板写入失败".into())
        }
    }

    fn received_image(&self, id: &str, from_name: &str, size: u32, thumb_png: &[u8], notify: bool) {
        self.listener.on_event(ClipEvent {
            kind: CLIP_IMAGE_OFFERED,
            id: id.into(),
            from: from_name.into(),
            size: f64::from(size),
            data: thumb_png.to_vec(),
            flag: notify,
            ..Default::default()
        });
    }

    fn write_image(&self, png: &[u8]) -> Result<(), String> {
        let ev = ClipEvent {
            kind: CLIP_WRITE_IMAGE,
            data: png.to_vec(),
            ..Default::default()
        };
        if self.asks.ask(&*self.listener, ev, REPLY_TIMEOUT) {
            Ok(())
        } else {
            Err("图片没能写进剪贴板".into())
        }
    }

    fn notice(&self, text: &str) {
        self.listener.on_event(ClipEvent {
            kind: CLIP_NOTICE,
            text: text.into(),
            ..Default::default()
        });
    }

    fn transfer_done(
        &self,
        id: &str,
        from_name: &str,
        name: &str,
        size: u64,
        kind: u8,
        path: &str,
        to_clipboard: bool,
    ) {
        self.listener.on_event(ClipEvent {
            kind: CLIP_TRANSFER_DONE,
            id: id.into(),
            from: from_name.into(),
            name: name.into(),
            size: size as f64,
            code: u32::from(kind),
            text: path.into(),
            flag: to_clipboard,
            ..Default::default()
        });
    }

    fn transfer_failed(&self, from_name: &str, reason: &str) {
        self.listener.on_event(ClipEvent {
            kind: CLIP_TRANSFER_FAILED,
            from: from_name.into(),
            text: reason.into(),
            ..Default::default()
        });
    }

    fn transfer_pending(
        &self,
        id: &str,
        from_name: &str,
        name: &str,
        size: u64,
        expires_at_ms: u64,
        risky: bool,
    ) {
        self.listener.on_event(ClipEvent {
            kind: CLIP_TRANSFER_PENDING,
            id: id.into(),
            from: from_name.into(),
            name: name.into(),
            size: size as f64,
            expires_at_ms: expires_at_ms as f64,
            flag: risky,
            ..Default::default()
        });
    }

    fn transfer_progress(&self, id: &str, done: u64, total: u64, outgoing: bool) {
        self.listener.on_event(ClipEvent {
            kind: CLIP_TRANSFER_PROGRESS,
            id: id.into(),
            done: done as f64,
            size: total as f64,
            outgoing,
            ..Default::default()
        });
    }

    fn transfer_state(
        &self,
        id: &str,
        state: u8,
        reason: &str,
        name: &str,
        size: u64,
        peer: &str,
        outgoing: bool,
    ) {
        self.listener.on_event(ClipEvent {
            kind: CLIP_TRANSFER_STATE,
            id: id.into(),
            code: u32::from(state),
            text: reason.into(),
            name: name.into(),
            size: size as f64,
            from: peer.into(),
            outgoing,
            ..Default::default()
        });
    }
}

/// 「发送到」页可选的在线设备；`key` 发送时原样传回。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct SharePeer {
    pub key: String,
    pub name: String,
    pub online: bool,
    /// 对方开着文件互传；关着时「发送到」发不过去
    pub files: bool,
    /// 版本兼容；false 表示需升级清风输入法
    pub compat: bool,
}

/// 「发送到」的结果。`kind`：ok / noPeer / offline / tooLarge / tooLong / disabled / filesOff / peerNoFiles /
/// peerIncompatible / notRunning / empty / failed；`limit` 只在 tooLarge（MB）与 tooLong（KB）时有值。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ShareResult {
    pub kind: String,
    pub limit: u32,
}

impl From<Res> for ShareResult {
    fn from(r: Res) -> Self {
        let (kind, limit) = match r {
            Res::Ok => ("ok", 0),
            Res::NoPeer => ("noPeer", 0),
            Res::Offline => ("offline", 0),
            Res::TooLarge { max_mb } => ("tooLarge", max_mb),
            Res::TooLong { max_kb } => ("tooLong", max_kb),
            Res::Disabled => ("disabled", 0),
            Res::FilesOff => ("filesOff", 0),
            Res::PeerNoFiles => ("peerNoFiles", 0),
            Res::PeerIncompatible => ("peerIncompatible", 0),
            Res::NotRunning => ("notRunning", 0),
            Res::Empty => ("empty", 0),
            Res::Failed => ("failed", 0),
        };
        Self {
            kind: kind.into(),
            limit,
        }
    }
}

/// 「发送文件」的结果：成功时 `id` 为这次传输的 id（取消、对上进度用），否则为空。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct ShareFileResult {
    pub result: ShareResult,
    pub id: String,
}

/// 数据同步句柄，与 [`WindCore`] 同生命周期。
///
/// `Clone` 只复制内部的 `Arc`：napi 层的 `commandAsync` 要把句柄带进工作线程（`command` 会阻塞最长 60 秒，
/// 不能占着 ArkTS 线程——输入法进程里那条线程同时在处理按键）。
#[derive(Clone)]
pub struct SyncHandle {
    inner: Arc<MobileSync>,
    asks: Arc<Asks>,
}

impl SyncHandle {
    /// - `user_dir`：用户目录（与构造核心的 `user_root` 同一个）
    /// - `state_dir`：本地状态目录（与构造核心的 `local_root` 同一个）
    /// - `device_name`：系统里的设备名（取不到传空串）；`device_model`：厂商与型号。
    ///   设置里没填名称时作默认显示名，并派生新设备的设备号
    /// - `receive_dir`：互传文件先落的目录（应用私有）
    pub fn new(
        core: &WindCore,
        user_dir: &str,
        state_dir: &str,
        device_name: &str,
        device_model: &str,
        desktop: bool,
        receive_dir: &str,
    ) -> Self {
        Self {
            asks: Arc::default(),
            inner: MobileSync::new(
                Path::new(user_dir),
                Path::new(state_dir),
                core.core.clone(),
                DeviceHint {
                    name: device_name.to_string(),
                    model: device_model.to_string(),
                    desktop,
                },
                Path::new(receive_dir),
            ),
        }
    }

    /// `{settings, installed, has_secret}`（JSON，不含机密）
    pub fn get_settings(&self) -> String {
        self.inner.get_settings()
    }

    /// 入参为同步设置 JSON；校验失败返回原因，不落盘
    pub fn set_settings(&self, json: &str) -> Result<String, String> {
        self.inner.set_settings(json)
    }

    /// 同步状态 JSON：`{enabled, phase, last_ok, last_error, pending, conflicts, …}`
    pub fn status(&self) -> String {
        self.inner.status()
    }

    /// 执行同步命令，阻塞至有回执（最多 60 秒），**必须在后台线程调用**。
    /// 回执可能含密钥（`export_key`），不要记日志。
    pub fn command(&self, op: &str, args_json: &str) -> Result<String, String> {
        self.inner.command(op, args_json)
    }

    /// 到期则后台起一轮同步并立即返回 true（键盘弹出时调用，耗时可忽略）。
    /// 秒数是 JS number（f64）进来的：负数与 NaN 按 0 处理，即「立刻到期」。
    pub fn sync_if_due(&self, min_interval_secs: f64) -> bool {
        self.inner.sync_if_due(min_interval_secs as u64)
    }

    /// 接上剪贴板收件、写入与互传的事件（进程内一次）
    pub fn set_clip_listener(&self, listener: Arc<dyn ClipListener>) {
        self.inner.set_clip_sink(Arc::new(EventSink {
            listener,
            asks: self.asks.clone(),
        }));
    }

    /// 应答带应答号的事件（写系统剪贴板、插入图片）：是否成功。号不在等（已超时）时忽略
    pub fn clip_reply(&self, ask: u32, ok: bool) {
        self.asks.reply(ask, ok);
    }

    /// 键盘显示：开着「同步剪贴板」时起局域网监听与发现（立即返回）
    pub fn clip_start(&self) {
        self.inner.clip_start();
    }

    /// 键盘收起：停掉局域网监听与公告（立即返回）
    pub fn clip_stop(&self) {
        self.inner.clip_stop();
    }

    /// 「发送到」页打开：键盘没显示也拉起局域网引擎（可叠加，立即返回）
    pub fn clip_share_session_start(&self) {
        self.inner.clip_share_session_start();
    }

    /// 「发送到」页关闭：键盘仍显示时引擎继续运行（立即返回）
    pub fn clip_share_session_end(&self) {
        self.inner.clip_share_session_end();
    }

    /// 当前在线的同圈设备（毫秒级，不等网络）；引擎没在运行为空
    pub fn clip_share_peers(&self) -> Vec<SharePeer> {
        self.inner
            .clip_share_peers()
            .into_iter()
            .map(|p| SharePeer {
                key: p.key,
                name: p.name,
                online: p.online,
                files: p.files,
                compat: p.compat,
            })
            .collect()
    }

    /// 已发出、对方还没取完的份数；引擎没在运行为 0，同步线程忙、答不上来为 `None`。
    /// 最多阻塞约 2 秒，**须在后台线程调用**
    pub fn clip_share_pending(&self) -> Option<u32> {
        self.inner.clip_share_pending()
    }

    /// 把文字只发给 `key` 指的设备并等回执（最多约 8.5 秒，**须在后台线程调用**）
    pub fn clip_send_text(&self, key: &str, text: String) -> ShareResult {
        self.inner.clip_send_to(key, ShareWhat::Text(text)).into()
    }

    /// 把图片（PNG / JPEG / WebP / GIF / BMP 原文件）只发给 `key` 指的设备并等回执（同上）
    pub fn clip_send_image(&self, key: &str, bytes: Vec<u8>) -> ShareResult {
        self.inner.clip_send_to(key, ShareWhat::Image(bytes)).into()
    }

    /// 把 `path` 处的普通文件只发给 `key` 指的设备，等对方回执预告（最多约 8.5 秒，**须在后台线程调用**）。
    /// 收路径而不是描述符：ArkTS 的文件对象回收时会关描述符，与核心接管描述符的约定冲突。返回后即可删掉该路径
    /// （核心持着已打开的描述符）。进度与结局经 [`CLIP_TRANSFER_PROGRESS`] / [`CLIP_TRANSFER_STATE`] 报告
    pub fn clip_send_file(&self, key: &str, path: &str, name: &str) -> ShareFileResult {
        let opened = std::fs::File::open(path).and_then(|f| f.metadata().map(|m| (f, m.len())));
        let (file, size) = match opened {
            Ok(v) => v,
            Err(e) => {
                tracing::warn!("要发送的文件打不开：{e}");
                return ShareFileResult {
                    result: Res::Failed.into(),
                    id: String::new(),
                };
            }
        };
        let r = self
            .inner
            .clip_send_file(key, file.into_raw_fd(), name, size);
        ShareFileResult {
            result: r.result.into(),
            id: r.id,
        }
    }

    /// 接受待确认的文件；已过期、磁盘不足、已处理时回原因。**须在后台线程调用**
    pub fn transfer_accept(&self, id: &str) -> Result<(), String> {
        self.inner.transfer_accept(id)
    }

    /// 拒绝待确认的文件，对方随之得知。**须在后台线程调用**
    pub fn transfer_reject(&self, id: &str) -> Result<(), String> {
        self.inner.transfer_reject(id)
    }

    /// 取消一份传输（收或发、待确认或进行中），对方随之得知。**须在后台线程调用**
    pub fn transfer_cancel(&self, id: &str) -> Result<(), String> {
        self.inner.transfer_cancel(id)
    }

    /// 本机复制了这段文本；`excluded` = 来源标了敏感，不发送。立即返回
    pub fn on_local_copy(&self, text: &str, excluded: bool) {
        self.inner.on_local_copy(text, excluded);
    }

    /// 本机复制了图片（PNG）。开了「同步图片」且引擎在运行时向局域网同圈设备发预告。立即返回
    pub fn on_local_image_copy(&self, png: Vec<u8>) {
        self.inner.on_local_image_copy(png);
    }

    /// 用户点选了同步来的图片：向来源设备取原图，成功后经 [`CLIP_WRITE_IMAGE`] 交回。
    /// 阻塞至取完（最多 60 秒），**必须在后台线程调用**
    pub fn fetch_image(&self, id: &str) -> Result<(), String> {
        self.inner.fetch_image(id)
    }

    /// 宿主把这段文本写进系统剪贴板**之前**调用：随后的复制回调不发出
    pub fn written_by_us(&self, text: &str) {
        self.inner.written_by_us(text);
    }

    /// 停止同步线程，幂等
    pub fn shutdown(&self) {
        self.inner.shutdown();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 收到要应答的事件就在别的线程上回 `answer`（`None` = 不回）
    struct Replier {
        asks: Arc<Asks>,
        answer: Option<bool>,
        seen: Mutex<Vec<ClipEvent>>,
    }

    impl ClipListener for Replier {
        fn on_event(&self, ev: ClipEvent) {
            if let (true, Some(ok)) = (ev.ask != 0, self.answer) {
                let (asks, id) = (self.asks.clone(), ev.ask);
                std::thread::spawn(move || asks.reply(id, ok));
            }
            self.seen.lock().unwrap().push(ev);
        }
    }

    fn sink(answer: Option<bool>) -> (EventSink, Arc<Replier>) {
        let asks = Arc::<Asks>::default();
        let l = Arc::new(Replier {
            asks: asks.clone(),
            answer,
            seen: Mutex::default(),
        });
        (
            EventSink {
                listener: l.clone(),
                asks,
            },
            l,
        )
    }

    #[test]
    fn write_clipboard_waits_for_the_answer() {
        let (s, l) = sink(Some(true));
        assert_eq!(s.write_clipboard("甲"), Ok(()));
        assert_eq!(l.seen.lock().unwrap()[0].text, "甲");
        assert!(s.asks.lock().is_empty(), "应答完不留等待项");
        let (s, _) = sink(Some(false));
        assert!(s.write_image(&[1, 2]).is_err());
    }

    #[test]
    fn unanswered_ask_times_out_and_late_reply_is_ignored() {
        let (s, l) = sink(None);
        assert!(
            !s.asks
                .ask(&*l, ClipEvent::default(), Duration::from_millis(20))
        );
        let id = l.seen.lock().unwrap()[0].ask;
        assert_ne!(id, 0);
        s.asks.reply(id, true);
        assert!(s.asks.lock().is_empty());
    }

    #[test]
    fn transfer_events_keep_their_fields() {
        let (s, l) = sink(None);
        s.transfer_pending("t1", "书房", "a.apk", 9, 77, true);
        s.transfer_progress("t1", 3, 9, false);
        s.transfer_state("t1", 5, "断了", "a.apk", 9, "书房", true);
        s.transfer_done("t1", "书房", "a.apk", 9, 1, "/r/a.apk", false);
        let seen = l.seen.lock().unwrap();
        assert_eq!(
            (seen[0].kind, seen[0].expires_at_ms, seen[0].flag),
            (CLIP_TRANSFER_PENDING, 77.0, true)
        );
        assert_eq!((seen[1].done, seen[1].size), (3.0, 9.0));
        assert_eq!(
            (seen[2].code, seen[2].text.as_str(), seen[2].outgoing),
            (5, "断了", true)
        );
        assert_eq!((seen[3].code, seen[3].text.as_str()), (1, "/r/a.apk"));
    }
}
