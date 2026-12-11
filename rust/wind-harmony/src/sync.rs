//! 数据同步的投影：[`wind_mobile::sync::MobileSync`] 的薄包装。
//!
//! 同步逻辑（加密、后端、冲突、设备名册）全在主仓；这里只把 JSON 字符串进出的门面暴露给 ArkTS。
//! 状态目录必须与构造 [`crate::WindCore`] 的 `local_root` 同一个：核心的本地目录
//! 就是桌面语义里的 `%LOCALAPPDATA%/WindInput`，同步的设置、状态与机密放其下 `sync/`。
//!
//! 错误一律 `Err(String)`（门面给的中文原文，可直接展示），napi 层转成 JS 异常。

use std::path::Path;
use std::sync::Arc;

use wind_mobile::sync::{DeviceHint, MobileSync};

use crate::WindCore;

/// 数据同步句柄，与 [`WindCore`] 同生命周期。
///
/// `Clone` 只复制内部的 `Arc`：napi 层的 `commandAsync` 要把句柄带进工作线程（`command` 会阻塞最长 60 秒，
/// 不能占着 ArkTS 线程——输入法进程里那条线程同时在处理按键）。
#[derive(Clone)]
pub struct SyncHandle {
    inner: Arc<MobileSync>,
}

impl SyncHandle {
    /// - `user_dir`：用户目录（与构造核心的 `user_root` 同一个）
    /// - `state_dir`：本地状态目录（与构造核心的 `local_root` 同一个）
    /// - `device_name`：系统里的设备名（取不到传空串）；`device_model`：厂商与型号。
    ///   设置里没填名称时作默认显示名，并派生新设备的设备号
    pub fn new(
        core: &WindCore,
        user_dir: &str,
        state_dir: &str,
        device_name: &str,
        device_model: &str,
        desktop: bool,
    ) -> Self {
        Self {
            inner: MobileSync::new(
                Path::new(user_dir),
                Path::new(state_dir),
                core.core.clone(),
                DeviceHint {
                    name: device_name.to_string(),
                    model: device_model.to_string(),
                    desktop,
                },
                // 互传文件的落地目录（安卓由宿主传 cacheDir 下的目录）。鸿蒙还没接互传，先放本地状态目录下：
                // 应用私有、不在用户目录里，不会被当用户文件同步出去
                &Path::new(state_dir).join("receive"),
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

    /// 停止同步线程，幂等
    pub fn shutdown(&self) {
        self.inner.shutdown();
    }
}
