//! 鸿蒙绑定层：把 [`wind_mobile`] 的移动端门面投影成 N-API 能表达的类型。
//!
//! # 这一层只做投影
//!
//! 输入法的实际行为全在主仓 `wind-mobile`（与安卓共用）。本 crate 只负责鸿蒙专属的三件事：
//!
//! 1. **类型投影**：核心类型 ↔ 扁平对象（N-API 不能表达带载荷的枚举，统一摊平成带 `kind` 的对象）
//! 2. **日志落地**：tracing → hilog（[`hilog`] 模块）
//! 3. **产物形态**：`cdylib`，ArkTS 侧 `import wind from 'libwind_harmony.so'`
//!
//! # 结构：纯 Rust 会话 + 薄 napi 包装
//!
//! [`WindCore`] 是纯 Rust，host 上 `cargo test` 直接测（数据取主仓 `build_dev/data`）。
//! [`napi`](crate::napi) 模块只在 `target_env = "ohos"` 下编译，把每个方法逐个转发给它，
//! 并把反向通道接到 ArkTS 回调的 `ThreadsafeFunction` 上。投影类型的 `#[napi(object)]`
//! 同样只在鸿蒙目标上生效。
//!
//! 对外形状照抄安卓 `wind-android` 的 `WindCore`，两端壳的调用序列可以逐行对照。

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use wind_mobile::{
    CandidateFrame, CandidateWindow as CoreCandidateWindow, EditOp as CoreEditOp,
    InputStatus as CoreStatus, KeyOutcome, KeySource as CoreKeySource, LayoutEntry, MobileCommand,
    MobileCore, MobileEventSink, PressKey as CorePressKey, SchemaEntry,
    TextSegment as CoreTextSegment,
};

pub mod desktop_candidate;
#[cfg(target_env = "ohos")]
mod hilog;
#[cfg(target_env = "ohos")]
pub mod napi;
pub mod scheme;
pub mod sync;
pub mod toml_text;

pub use scheme::{SchemeDeleteInfo, SchemeImportInfo, SchemePreviewInfo};
pub use sync::*;
/// 提示的类别，从核心原样透出
pub use wind_mobile::NoticeKind;

#[cfg(target_env = "ohos")]
use napi_derive_ohos::napi as napi_attr;

// ── 投影类型 ────────────────────────────────────────────────────────

/// 一次编辑操作（[`wind_mobile::EditOp`] 的投影），按 `kind` 分派到 `InputClient` 调用。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EditOp {
    /// 0=Commit 1=SetComposition 2=DeleteBackward 3=ReplaceBackward 4=MoveCursor
    pub kind: u32,
    /// Commit/SetComposition/ReplaceBackward 的文本
    pub text: String,
    /// SetComposition 的插入符（字符数）；DeleteBackward/ReplaceBackward 的字符数
    pub count: u32,
    /// MoveCursor 的位移（正右负左）
    pub delta: i32,
}

pub const OP_COMMIT: u32 = 0;
pub const OP_SET_COMPOSITION: u32 = 1;
pub const OP_DELETE_BACKWARD: u32 = 2;
pub const OP_REPLACE_BACKWARD: u32 = 3;
pub const OP_MOVE_CURSOR: u32 = 4;

impl From<CoreEditOp> for EditOp {
    fn from(op: CoreEditOp) -> Self {
        let (kind, text, count, delta) = match op {
            CoreEditOp::Commit(text) => (OP_COMMIT, text, 0, 0),
            CoreEditOp::SetComposition { text, caret } => {
                (OP_SET_COMPOSITION, text, caret as u32, 0)
            }
            CoreEditOp::DeleteBackward { count } => {
                (OP_DELETE_BACKWARD, String::new(), count as u32, 0)
            }
            CoreEditOp::ReplaceBackward { count, text } => {
                (OP_REPLACE_BACKWARD, text, count as u32, 0)
            }
            CoreEditOp::MoveCursor { delta } => (OP_MOVE_CURSOR, String::new(), 0, delta),
        };
        Self {
            kind,
            text,
            count,
            delta,
        }
    }
}

/// 按键事件的同步结果：是否吃键 + 按序执行的编辑指令。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Default, Clone)]
pub struct KeyResult {
    /// 是否被引擎消费（false = 宿主执行默认行为）
    pub consumed: bool,
    pub ops: Vec<EditOp>,
    /// 模式是否变化（具体状态走推送通道）
    pub mode_changed: bool,
}

impl From<KeyOutcome> for KeyResult {
    fn from(o: KeyOutcome) -> Self {
        Self {
            consumed: o.consumed,
            ops: o.ops.into_iter().map(EditOp::from).collect(),
            mode_changed: o.mode_changed,
        }
    }
}

/// 候选帧：编码栏与候选栏一次渲染所需的数据（候选文本经 [`WindCore::candidates`] 拉）。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct CandidateUpdate {
    pub preedit: String,
    /// `preedit` 内的**字节**偏移
    pub preedit_caret: u32,
    pub mode_label: String,
    pub composing: bool,
    pub has_candidates: bool,
    pub selected: u32,
    pub page: u32,
    pub total_pages: u32,
}

impl From<CandidateFrame> for CandidateUpdate {
    fn from(f: CandidateFrame) -> Self {
        Self {
            preedit: f.preedit,
            preedit_caret: f.preedit_caret as u32,
            mode_label: f.mode_label,
            composing: f.composing,
            has_candidates: f.has_candidates,
            selected: f.selected as u32,
            page: f.page as u32,
            total_pages: f.total_pages as u32,
        }
    }
}

/// 引擎当前模式真值。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct InputStatus {
    pub chinese_mode: bool,
    pub latin_input: bool,
    pub icon_label: String,
    pub full_width: bool,
    pub chinese_punct: bool,
    pub s2t_enabled: bool,
    pub s2t_shown: bool,
}

impl From<CoreStatus> for InputStatus {
    fn from(s: CoreStatus) -> Self {
        Self {
            chinese_mode: s.chinese_mode,
            latin_input: s.latin_input,
            icon_label: s.icon_label,
            full_width: s.full_width,
            chinese_punct: s.chinese_punct,
            s2t_enabled: s.s2t_enabled,
            s2t_shown: s.s2t_shown,
        }
    }
}

/// 可选方案条目。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct SchemaInfo {
    pub id: String,
    pub name: String,
    pub icon_label: String,
    pub active: bool,
}

impl From<SchemaEntry> for SchemaInfo {
    fn from(s: SchemaEntry) -> Self {
        Self {
            id: s.id,
            name: s.name,
            icon_label: s.icon_label,
            active: s.active,
        }
    }
}

/// 双拼布局。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct LayoutInfo {
    pub id: String,
    pub name: String,
    pub active: bool,
}

impl From<LayoutEntry> for LayoutInfo {
    fn from(l: LayoutEntry) -> Self {
        Self {
            id: l.id,
            name: l.name,
            active: l.active,
        }
    }
}

/// 分段正文的一段：`role` 为角色名（如 `pinyin_hint`），空 = 正文。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct TextSegment {
    pub text: String,
    pub role: Option<String>,
}

impl From<CoreTextSegment> for TextSegment {
    fn from(s: CoreTextSegment) -> Self {
        Self {
            text: s.text,
            role: s.role,
        }
    }
}

/// 候选全量的一个窗口。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct CandidateWindow {
    pub items: Vec<String>,
    pub offset: u32,
    /// 全量候选总数
    pub total: u32,
    /// 当前高亮候选的绝对下标
    pub selected: u32,
    /// 与 items 一一对应的注释（只有 `candidates_with_comments` 填）
    pub comments: Vec<String>,
    pub text_segments: Vec<Vec<TextSegment>>,
    /// 本次拉取触发了核心扩容重建：已显示的范围须整份重取
    pub rebuilt: bool,
}

impl From<CoreCandidateWindow> for CandidateWindow {
    fn from(w: CoreCandidateWindow) -> Self {
        Self {
            items: w.items,
            offset: w.offset as u32,
            total: w.total as u32,
            selected: w.selected as u32,
            comments: w.comments,
            text_segments: w
                .text_segments
                .into_iter()
                .map(|segs| segs.into_iter().map(TextSegment::from).collect())
                .collect(),
            rebuilt: w.rebuilt,
        }
    }
}

/// 宿主报上来的按键（[`wind_mobile::PressKey`] 摊平）。
///
/// `kind`：0=字符 1=空格 2=退格 3=回车 4=九宫格编码键。字符类取 `ch` 的**唯一**字符，
/// 空串或多字符视为不接（返回未吃键）。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone, Default)]
pub struct PressKey {
    pub kind: u32,
    pub ch: String,
    pub shifted: bool,
}

pub const KEY_CHAR: u32 = 0;
pub const KEY_SPACE: u32 = 1;
pub const KEY_BACKSPACE: u32 = 2;
pub const KEY_ENTER: u32 = 3;
pub const KEY_KEYPAD: u32 = 4;

impl PressKey {
    pub fn char(ch: &str, shifted: bool) -> Self {
        Self {
            kind: KEY_CHAR,
            ch: ch.to_string(),
            shifted,
        }
    }

    pub fn of(kind: u32) -> Self {
        Self {
            kind,
            ..Self::default()
        }
    }

    fn to_core(&self) -> Option<CorePressKey> {
        let single = || {
            let mut it = self.ch.chars();
            match (it.next(), it.next()) {
                (Some(c), None) => Some(c),
                _ => None,
            }
        };
        Some(match self.kind {
            KEY_CHAR => CorePressKey::Char {
                ch: single()?,
                shifted: self.shifted,
            },
            KEY_SPACE => CorePressKey::Space,
            KEY_BACKSPACE => CorePressKey::Backspace,
            KEY_ENTER => CorePressKey::Enter,
            KEY_KEYPAD => CorePressKey::Keypad { key: single()? },
            _ => return None,
        })
    }
}

/// 触屏键盘上的一个编码键（见 [`wind_mobile::TouchKey`]）：字符、中心坐标与尺寸。单位由宿主定
/// （鸿蒙用 vp），与 [`WindCore::press_at`] 的触点同一坐标系即可。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone, Default)]
pub struct TouchKey {
    pub ch: String,
    pub cx: f64,
    pub cy: f64,
    pub w: f64,
    pub h: f64,
}

/// 按键来源：0=触摸（数字不选候选）1=物理键盘（照电脑习惯）。
pub const SOURCE_TOUCH: u32 = 0;
pub const SOURCE_PHYSICAL: u32 = 1;

fn core_source(source: u32) -> CoreKeySource {
    if source == SOURCE_PHYSICAL {
        CoreKeySource::Physical
    } else {
        CoreKeySource::Touch
    }
}

/// ArkTS 可下达的引擎命令（[`MobileCommand`] 摊平）。
///
/// `kind`：0=切英文 1=选方案（`index`）2=中英标点 3=全半角 4=简繁 5=重载配置
/// 6=设双拼布局（`id`）。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone, Default)]
pub struct EngineCommand {
    pub kind: u32,
    pub index: u32,
    pub id: String,
}

pub const CMD_ENGLISH: u32 = 0;
pub const CMD_SELECT_SCHEMA: u32 = 1;
pub const CMD_TOGGLE_PUNCT: u32 = 2;
pub const CMD_TOGGLE_WIDTH: u32 = 3;
pub const CMD_TOGGLE_S2T: u32 = 4;
pub const CMD_RELOAD_CONFIG: u32 = 5;
pub const CMD_SET_SHUANGPIN_LAYOUT: u32 = 6;

impl EngineCommand {
    pub fn of(kind: u32) -> Self {
        Self {
            kind,
            ..Self::default()
        }
    }

    pub fn select_schema(index: u32) -> Self {
        Self {
            kind: CMD_SELECT_SCHEMA,
            index,
            ..Self::default()
        }
    }

    fn to_core(&self) -> Option<MobileCommand> {
        Some(match self.kind {
            CMD_ENGLISH => MobileCommand::English,
            CMD_SELECT_SCHEMA => MobileCommand::SelectSchema(self.index as usize),
            CMD_TOGGLE_PUNCT => MobileCommand::TogglePunct,
            CMD_TOGGLE_WIDTH => MobileCommand::ToggleWidth,
            CMD_TOGGLE_S2T => MobileCommand::ToggleS2t,
            CMD_RELOAD_CONFIG => MobileCommand::ReloadConfig,
            CMD_SET_SHUANGPIN_LAYOUT => MobileCommand::SetShuangpinLayout(self.id.clone()),
            _ => return None,
        })
    }
}

/// 配置字段（注册表一行）。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct ConfigField {
    pub key: String,
    pub ty: String,
    pub options: Vec<String>,
}

/// 写入配置的值（摊平）。`kind`：0=bool 1=int 2=float 3=str 4=str_list，只读对应的那一个字段。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone, Default)]
pub struct ConfigValue {
    pub kind: u32,
    pub b: Option<bool>,
    pub i: Option<i64>,
    pub f: Option<f64>,
    pub s: Option<String>,
    pub list: Option<Vec<String>>,
}

impl ConfigValue {
    fn to_core(&self) -> Result<wind_mobile::config_api::ConfigValue, String> {
        use wind_mobile::config_api::ConfigValue as M;
        let missing = || format!("配置值缺少 kind={} 对应的字段", self.kind);
        Ok(match self.kind {
            0 => M::Bool(self.b.ok_or_else(missing)?),
            1 => M::Int(self.i.ok_or_else(missing)?),
            2 => M::Float(self.f.ok_or_else(missing)?),
            3 => M::Str(self.s.clone().ok_or_else(missing)?),
            4 => M::StrList(self.list.clone().ok_or_else(missing)?),
            k => return Err(format!("未知的配置值类型 {k}")),
        })
    }
}

/// 一个已装方案：`locked` = 关不掉（英文是中英键切换的目标）。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct InstalledSchemaInfo {
    pub id: String,
    pub name: String,
    pub enabled: bool,
    pub locked: bool,
    /// 用户层有同名方案文件（用户导入的，或覆盖了自带方案的）：可删除 / 恢复自带版本
    pub user: bool,
    /// 随包自带层也有同名方案：`user && builtin` = 覆盖了自带（显示「恢复自带版本」），
    /// `!user && builtin` = 纯自带（不给删除）
    pub builtin: bool,
}

/// 候选长按菜单项。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct CandidateMenuItemInfo {
    pub label: String,
    pub action: String,
    pub enabled: bool,
}

/// 候选提示的一段。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct CandidateTooltipInfo {
    /// 段标题；空 = 无标题段
    pub title: Option<String>,
    pub inline: bool,
    pub lines: Vec<String>,
}

// ── 反向通道 ────────────────────────────────────────────────────────

/// 反向通道回调。核心的泵线程调用，**非 JS 线程**；napi 包装经 ThreadsafeFunction 投回。
pub trait UiEventListener: Send + Sync {
    fn on_candidates(&self, update: CandidateUpdate);
    fn on_hide_candidates(&self);
    fn on_status(&self, status: InputStatus);
    /// 一次性提示；`kind` 由核心给出，键盘开着时哪些要显示由宿主按类别定
    fn on_notice(&self, kind: NoticeKind, text: String);
}

struct ListenerSink(Arc<dyn UiEventListener>);

impl MobileEventSink for ListenerSink {
    fn on_candidates(&self, frame: CandidateFrame) {
        self.0.on_candidates(frame.into());
    }

    fn on_hide_candidates(&self) {
        self.0.on_hide_candidates();
    }

    fn on_status(&self, status: CoreStatus) {
        self.0.on_status(status.into());
    }

    fn on_notice(&self, kind: NoticeKind, text: String) {
        self.0.on_notice(kind, text);
    }
}

// ── 会话 ────────────────────────────────────────────────────────────

/// 核心「深栈操作」线程的栈大小。构造与 `ReloadConfig` / 切方案同步重建引擎，调用栈很深：
/// host 测试线程默认 2MB 实测会爆，8MB 够；鸿蒙 JS 线程与 libuv 工作线程的栈都不由我们定，
/// 所以这类操作一律另起本线程跑（同安卓 `wind-core-init` / `wind-core-switch` 后台线程）。
pub const CORE_STACK_BYTES: usize = 16 << 20;

/// 在 [`CORE_STACK_BYTES`] 栈的新线程里同步跑 `f` 并取回结果；`f` 里的 panic 原样续抛。
pub fn with_core_stack<T: Send>(f: impl FnOnce() -> T + Send) -> T {
    std::thread::scope(|s| {
        std::thread::Builder::new()
            .name("wind-core-heavy".into())
            .stack_size(CORE_STACK_BYTES)
            .spawn_scoped(s, f)
            .expect("起核心线程失败（系统线程资源耗尽）")
            .join()
            .unwrap_or_else(|e| std::panic::resume_unwind(e))
    })
}

/// 输入法核心会话：一个实例对应一个 InputMethodExtensionAbility 生命周期。
pub struct WindCore {
    core: Arc<MobileCore>,
    /// 方案导入 / 删除串行化：两者都是「改磁盘 → 刷新列表 → 重载」，交错会让刷新读到半截状态
    scheme_lock: Mutex<()>,
    /// 方案覆盖文件（`schema_overrides/{id}.toml`）的读改写串行化：扩展词库开关与方案设置
    /// 写的是同一个文件，两个写入并行时后写的会把先写的落盘结果盖掉
    override_lock: Mutex<()>,
}

impl WindCore {
    /// - `data_dir`: 出厂数据目录（rawfile 拷出的 `filesDir/data`）
    /// - `user_root`: 用户目录（config.toml、用户词库…，布局同桌面）
    /// - `local_root`: 本地目录（词库编译缓存与日志，可再生）
    /// - `schema`: 首装兜底方案 id；用户上次选过的优先
    pub fn new(
        data_dir: &str,
        user_root: &str,
        local_root: &str,
        schema: &str,
        listener: Arc<dyn UiEventListener>,
    ) -> Self {
        let core = MobileCore::new(
            Path::new(data_dir),
            Path::new(user_root),
            Path::new(local_root),
            schema,
            Arc::new(ListenerSink(listener)),
        );
        Self {
            core,
            scheme_lock: Mutex::new(()),
            override_lock: Mutex::new(()),
        }
    }

    /// `(用户层 schemas, 只读层 schemas 列表)`
    fn scheme_dirs(&self) -> Result<(PathBuf, Vec<PathBuf>), String> {
        let (user, system) = self.core.scheme_dirs();
        let user = user.ok_or_else(|| "取不到用户数据目录".to_string())?;
        Ok((user, system))
    }

    fn all_schema_ids(&self) -> Vec<String> {
        self.core
            .installed_schemas()
            .into_iter()
            .map(|s| s.id)
            .collect()
    }

    /// 这次改动要使哪些方案的引擎缓存失效：方案文件换了，就是这些方案（混输成员由核心扇出）；
    /// 只要动了方案文件以外的资源（词库、拆字表……），引用它的是哪些方案要解析各方案才知道，
    /// 保守起见对所有已装方案失效——这是低频操作，重建在下次使用时才发生。
    fn affected_schemes(&self, schema_ids: &[String], files: &[String]) -> Vec<String> {
        let only_schema_files = files
            .iter()
            .all(|f| !f.contains('/') && f.ends_with(".schema.toml"));
        if only_schema_files {
            schema_ids.to_vec()
        } else {
            let mut all = self.all_schema_ids();
            all.extend(schema_ids.iter().cloned());
            all
        }
    }

    /// 方案设置的写口：与扩展词库开关共用覆盖文件锁；成功后重载配置（引擎已由核心失效）。
    fn write_schema_settings(
        &self,
        write: impl FnOnce(&MobileCore) -> Result<(), String>,
    ) -> Result<(), String> {
        {
            let _guard = self.override_lock.lock().unwrap_or_else(|e| e.into_inner());
            write(&self.core)?;
        }
        self.core.run_command(MobileCommand::ReloadConfig);
        Ok(())
    }

    /// 方案包导入 / 删除落盘后：使涉及的方案缓存失效、重扫已装方案，再重载配置让可选方案与引擎跟上。
    fn after_scheme_change(&self, ids: &[String]) {
        self.core.on_schemes_changed(ids);
        self.core.run_command(MobileCommand::ReloadConfig);
    }

    /// 物理键盘按下（vk = wind-keys VK 码）。
    pub fn key_down(&self, vk: u32, modifiers: u32) -> KeyResult {
        self.core.key_down(vk, modifiers).into()
    }

    /// 软键盘按键。直出（密码框）时宿主**不得调用**。
    pub fn press(&self, key: &PressKey, source: u32) -> KeyResult {
        match key.to_core() {
            Some(k) => self.core.press(k, core_source(source)).into(),
            None => KeyResult::default(),
        }
    }

    /// 带触点的按键：同 [`Self::press`]，另把触点 `(x, y)` 交给邻键纠错。坐标系与
    /// [`Self::set_key_geometry`] 报的键位一致。前置条件同 `press`。
    pub fn press_at(&self, key: &PressKey, source: u32, x: f64, y: f64) -> KeyResult {
        match key.to_core() {
            Some(k) => self
                .core
                .press_at(k, core_source(source), x as f32, y as f32)
                .into(),
            None => KeyResult::default(),
        }
    }

    /// 报当前键盘各编码键（26 键的小写字母、九宫格的数字键）的中心与尺寸（邻键纠错用）。
    /// 布局或尺寸变了就重报，传空表 = 清除。`ch` 不是恰好一个字符的项丢弃。
    pub fn set_key_geometry(&self, keys: &[TouchKey]) {
        let keys = keys
            .iter()
            .filter_map(|k| {
                let mut it = k.ch.chars();
                match (it.next(), it.next()) {
                    (Some(ch), None) => Some(wind_mobile::TouchKey {
                        ch,
                        cx: k.cx as f32,
                        cy: k.cy as f32,
                        w: k.w as f32,
                        h: k.h as f32,
                    }),
                    _ => None,
                }
            })
            .collect();
        self.core.set_key_geometry(keys);
    }

    /// 「原样上屏」键：文本缓冲模式下进缓冲，否则 `consumed=false` 由宿主上屏。
    pub fn press_literal(&self, text: &str) -> KeyResult {
        self.core.press_literal(text).into()
    }

    pub fn set_auto_space(&self, on: bool) {
        self.core.set_auto_space(on);
    }

    /// 触屏字符键的「按键 → 动作」绑定（手机专用，空串 = 不绑）。格式：空白分隔的 `键=动作`，
    /// 如 `,=select:2 .=select:3`（有候选时逗号选次选、句号选三选）。只管触屏点按，
    /// 外接键盘与电脑端的 `keys.*` 不受影响。（安卓 wind-android 同名）
    pub fn set_touch_key_bindings(&self, spec: &str) {
        self.core.set_touch_key_bindings(spec);
    }

    pub fn focus_gained(&self) {
        self.core.focus_gained();
    }

    pub fn focus_lost(&self) {
        self.core.focus_lost();
    }

    /// 光标前的正文（不含组合区），联想用。
    pub fn set_preceding_text(&self, text: String) {
        self.core.set_preceding_text(text);
    }

    /// 光标被挪动或正文被改过之后报（没有组合区时）：光标前后各几十个字，`selection` = 有选区。
    /// 核心自己分辨是不是自己上屏的回声；用户挪了光标就收掉旧联想，开着光标联想时按新位置出联想
    /// （候选经界面回调推来）。返回是否出了联想。
    pub fn cursor_moved(&self, before: String, after: String, selection: bool) -> bool {
        self.core.cursor_moved(before, after, selection)
    }

    /// 暂停 / 恢复学习（无痕）。每次 inputStart 都要按当前输入框显式传一次。
    pub fn set_learning_suspended(&self, on: bool) {
        self.core.set_learning_suspended(on);
    }

    /// 下达引擎命令；未知命令返回 false。状态变化经回调异步推送。
    pub fn run_command(&self, cmd: &EngineCommand) -> bool {
        match cmd.to_core() {
            Some(c) => {
                self.core.run_command(c);
                true
            }
            None => false,
        }
    }

    /// 可选方案列表，下标即 [`EngineCommand::select_schema`] 的 `index`。
    pub fn schemas(&self) -> Vec<SchemaInfo> {
        self.core
            .schemas()
            .into_iter()
            .map(SchemaInfo::from)
            .collect()
    }

    /// 活跃方案的手动音节分隔符；`None` = 不摆「分词」键。
    pub fn separator_key(&self) -> Option<String> {
        self.core.separator_key().map(|c| c.to_string())
    }

    pub fn candidates(&self, offset: u32, limit: u32) -> CandidateWindow {
        self.core.candidates(offset as usize, limit as usize).into()
    }

    pub fn candidates_with_comments(&self, offset: u32, limit: u32) -> CandidateWindow {
        self.core
            .candidates_with_comments(offset as usize, limit as usize)
            .into()
    }

    /// 当前视图页的候选（与候选帧的 page / selected 同一页；`offset` 为页首绝对下标）。
    /// 电脑形态候选窗按页画，用它而不自己推页长。
    pub fn page_candidates(&self, with_comments: bool) -> CandidateWindow {
        self.core.page_candidates(with_comments).into()
    }

    /// 鼠标点候选窗翻页箭头：只翻页不上屏，新页经候选帧推送。
    pub fn page_click(&self, down: bool) {
        self.core.page_click(down);
    }

    /// 按**绝对下标**选词。
    pub fn select_candidate(&self, index: u32) -> KeyResult {
        self.core.select_candidate(index as usize).into()
    }

    /// 同 [`Self::select_candidate`]，但英文选词后不补空格。
    pub fn select_candidate_plain(&self, index: u32) -> KeyResult {
        self.core.select_candidate_plain(index as usize).into()
    }

    pub fn candidate_menu(&self, index: u32) -> Vec<CandidateMenuItemInfo> {
        self.core
            .candidate_menu(index as usize)
            .into_iter()
            .map(|m| CandidateMenuItemInfo {
                label: m.label,
                action: m.action,
                enabled: m.enabled,
            })
            .collect()
    }

    pub fn candidate_tooltip(&self, index: u32) -> Vec<CandidateTooltipInfo> {
        self.core
            .candidate_tooltip(index as usize)
            .into_iter()
            .map(|s| CandidateTooltipInfo {
                title: s.title,
                inline: s.inline,
                lines: s.lines,
            })
            .collect()
    }

    /// 当前方案的字根字体文件（绝对路径），显示提示里的拆字段用；方案没配时为 `None`。
    pub fn chaizi_font(&self) -> Option<String> {
        self.core.chaizi_font()
    }

    pub fn candidate_menu_run(&self, index: u32, action: &str) -> bool {
        self.core.candidate_menu_run(index as usize, action)
    }

    pub fn shuangpin_layouts(&self) -> Vec<LayoutInfo> {
        self.core
            .shuangpin_layouts()
            .into_iter()
            .map(LayoutInfo::from)
            .collect()
    }

    // ── 设置页：配置读写（引擎项只能走这里）──────────────────────────

    /// 当前生效配置的全量快照（TOML 文本）。
    pub fn config_snapshot(&self) -> String {
        self.core.config_snapshot()
    }

    /// 出厂默认配置快照（TOML 文本）。
    pub fn config_defaults(&self) -> String {
        self.core.config_defaults()
    }

    pub fn config_registry(&self) -> Vec<ConfigField> {
        self.core
            .config_registry()
            .into_iter()
            .map(|f| ConfigField {
                key: f.key,
                ty: f.ty,
                options: f.options,
            })
            .collect()
    }

    /// 写一个配置键到用户层。只写盘，生效要另发 `ReloadConfig`。
    pub fn config_set(&self, key: &str, value: &ConfigValue) -> Result<(), String> {
        self.core.config_set(key, value.to_core()?)
    }

    pub fn installed_schemas(&self) -> Vec<InstalledSchemaInfo> {
        let (user_dir, system_dirs) = self.core.scheme_dirs();
        self.core
            .installed_schemas()
            .into_iter()
            .map(|s| {
                let (user, builtin) = scheme::layers_of(&s.id, user_dir.as_deref(), &system_dirs);
                InstalledSchemaInfo {
                    id: s.id,
                    name: s.name,
                    enabled: s.enabled,
                    locked: s.locked,
                    user,
                    builtin,
                }
            })
            .collect()
    }

    /// 启用 / 停用方案。只写盘，生效要另发 `ReloadConfig`。
    pub fn set_schema_enabled(&self, id: &str, on: bool) -> Result<(), String> {
        self.core.set_schema_enabled(id, on)
    }

    /// 调整启用方案顺序。只写盘，生效要另发 `ReloadConfig`。
    pub fn set_schema_order(&self, order: &[String]) -> Result<(), String> {
        self.core.set_schema_order(order)
    }

    // ── 九宫格 / 触摸键盘 ──────────────────────────────────────────────

    /// 切换九宫格形态（换到 / 换离九宫格布局时调用）。正在组的编码先清掉，
    /// 返回清空产生的编辑指令（无编码时为空）。
    pub fn set_keypad(&self, on: bool) -> KeyResult {
        self.core.set_keypad(on).into()
    }

    /// 指定方案能否用九宫格输入（全拼；双拼限纯字母布局）。键盘列表据此给不给九宫格那一格。
    pub fn keypad_supported(&self, schema_id: &str) -> bool {
        self.core.keypad_supported(schema_id)
    }

    /// 九宫格解码此刻是否生效（开了且活跃方案是拼音类）。
    pub fn keypad_active(&self) -> bool {
        self.core.keypad_active()
    }

    /// 触摸键盘的 `;` 是否进快捷输入（默认关：当普通标点）。物理键盘不受影响。
    pub fn set_touch_quick_trigger(&self, on: bool) {
        self.core.set_touch_quick_trigger(on);
    }

    /// 首单元的几种读法（展开页左栏画它）：同一串字母的不同切分、模糊音兄弟、只取声母。
    /// 没得选 / 非全拼 / 无编码时为空。不改编码，只影响候选。
    pub fn leading_readings(&self) -> Vec<LeadingReadingInfo> {
        self.core
            .leading_readings()
            .into_iter()
            .map(|r| LeadingReadingInfo {
                label: r.label,
                head: r.head,
                orig_len: r.orig_len as u32,
                selected: r.selected,
            })
            .collect()
    }

    /// 选定首单元的一种读法，候选按它重算。读法已过期（编码变了）时返回 `None`。
    pub fn set_leading_reading(&self, head: &str, orig_len: u32) -> Option<KeyResult> {
        self.core
            .set_leading_reading(head, orig_len as usize)
            .map(Into::into)
    }

    // ── 设置页：附加词库 / 方案设置 / 表单 ──────────────────────────────

    /// 方案的附加词库（拼音细胞词库、五笔 Emoji / 行政区域…）及当前开关；不含主库。
    pub fn schema_dicts(&self, schema_id: &str) -> Vec<SchemaDictItem> {
        self.core
            .schema_dicts(schema_id)
            .into_iter()
            .map(|d| SchemaDictItem {
                id: d.id,
                label: d.label,
                description: d.description,
                enabled: d.enabled,
            })
            .collect()
    }

    /// 开 / 关一个附加词库：落盘到方案覆盖并即时生效（已加载的引擎热切换或重建）。
    pub fn set_schema_dict_enabled(
        &self,
        schema_id: &str,
        dict_id: &str,
        on: bool,
    ) -> Result<(), String> {
        let _guard = self.override_lock.lock().unwrap_or_else(|e| e.into_inner());
        self.core.set_schema_dict_enabled(schema_id, dict_id, on)
    }

    /// 方案信息头与按方案类型筛好的设置项（自定义行为 / 码表覆盖 / 辅助码 / 整句输入 / 双拼布局）。
    /// 未知方案 → Err。数据落点与 PC 同一份 `schema_overrides/{id}.toml`。
    pub fn schema_settings(&self, schema_id: &str) -> Result<SchemaSettingsInfo, String> {
        self.core
            .schema_settings(schema_id)
            .map(SchemaSettingsInfo::from)
    }

    /// 写一项方案设置（值一律字符串：`"true"` / `"3"` / `"english"`），等于方案文件原值即删键。
    /// 写完使该方案引擎失效并重载配置。只接受 [`Self::schema_settings`] 列出的键。
    pub fn set_schema_setting(
        &self,
        schema_id: &str,
        key: &str,
        value: &str,
    ) -> Result<(), String> {
        self.write_schema_settings(|core| core.set_schema_setting(schema_id, key, Some(value)))
    }

    /// 恢复一项：删掉覆盖层的这个键，回到方案文件 / 全局的值。
    pub fn reset_schema_setting(&self, schema_id: &str, key: &str) -> Result<(), String> {
        self.write_schema_settings(|core| core.set_schema_setting(schema_id, key, None))
    }

    /// 全部恢复默认：删掉详情页管理的全部键。扩展词库开关等覆盖层里的其它内容保留。
    pub fn reset_schema_settings(&self, schema_id: &str) -> Result<(), String> {
        self.write_schema_settings(|core| core.reset_schema_settings(schema_id))
    }

    /// 方案的完整设置表单：生效值 / 方案默认 / 方案预设三张表（TOML 文本，顶层键为
    /// `schema.<类型>.<项>`），混输另给成员。与电脑版 `schema.getSettings` 同口径。
    pub fn scheme_form(&self, schema_id: &str) -> Result<SchemeFormInfo, String> {
        self.core.scheme_form(schema_id).map(|f| SchemeFormInfo {
            effective: f.effective,
            default_values: f.default,
            builtin: f.builtin,
            members: f.members,
        })
    }

    /// 改方案的表单项：`sets` 写入、`resets` 恢复方案默认；一项不合格整批不写。写完重载配置。
    /// 与 [`Self::set_schema_setting`] 共用覆盖文件锁。摊平的值缺字段时在动盘之前就整批拒绝。
    pub fn apply_scheme_form(
        &self,
        schema_id: &str,
        sets: &[SchemeFormSet],
        resets: &[String],
    ) -> Result<(), String> {
        let sets = sets
            .iter()
            .map(|s| Ok((s.key.clone(), s.value.to_core()?)))
            .collect::<Result<Vec<_>, String>>()?;
        let resets = resets.to_vec();
        self.write_schema_settings(|core| core.scheme_form_apply(schema_id, sets, resets))
    }

    /// emoji 附加模块（内置 + 用户放进 `emoji/` 的表）及当前开关。
    pub fn emoji_modules(&self) -> Vec<EmojiModuleInfo> {
        self.core
            .emoji_modules()
            .into_iter()
            .map(|m| EmojiModuleInfo {
                id: m.id,
                label: m.label,
                description: m.description,
                user: m.user,
                enabled: m.enabled,
            })
            .collect()
    }

    /// 打开 / 关闭一个 emoji 附加模块。只写盘，生效要另发 `ReloadConfig`。
    pub fn set_emoji_module(&self, id: &str, on: bool) -> Result<(), String> {
        self.core.set_emoji_module(id, on)
    }

    // ── 设置页：方案包导入 / 删除 ──────────────────────────────────────

    /// 预览一个方案包（只读，不落盘）。`path` 是应用沙箱里的文件路径，不是 URI。
    pub fn scheme_preview(&self, path: &str) -> Result<SchemePreviewInfo, String> {
        let (user, system) = self.scheme_dirs()?;
        scheme::preview(Path::new(path), &user, &system)
    }

    /// 导入方案包。`replace=false` 时已存在的文件跳过。成功后使引擎缓存失效、刷新已装方案并重载配置。
    /// 包内 `config_patch.toml` 本版本不应用。导入与删除串行：同一时刻只跑一个。
    pub fn scheme_import(&self, path: &str, replace: bool) -> Result<SchemeImportInfo, String> {
        let _guard = self.scheme_lock.lock().unwrap_or_else(|e| e.into_inner());
        let (user, _) = self.scheme_dirs()?;
        let r = scheme::import(Path::new(path), &user, replace);
        // 中途失败也要刷新：落盘是逐文件的，失败时磁盘可能已经变了一部分，无从得知是哪些方案
        // 受影响，保守起见全部失效
        let ids = match &r {
            Ok(i) => self.affected_schemes(&i.schema_ids, &i.imported),
            Err(_) => self.all_schema_ids(),
        };
        self.after_scheme_change(&ids);
        r
    }

    /// 删除用户层方案（用户自己导入的，或覆盖了自带方案的那份——即「恢复自带版本」）。
    /// 共享文件保留，只读层永不删；用户层文件在只读层有同路径副本的不受共享保护。
    pub fn scheme_delete(&self, id: &str) -> Result<SchemeDeleteInfo, String> {
        let _guard = self.scheme_lock.lock().unwrap_or_else(|e| e.into_inner());
        let (user, system) = self.scheme_dirs()?;
        let keep: Vec<String> = self
            .core
            .installed_schemas()
            .into_iter()
            .map(|s| s.id)
            .filter(|s| s != id)
            .collect();
        let r = scheme::delete(id, &user, &system, &keep);
        let ids = match &r {
            Ok(i) => {
                let mut changed = i.schema_ids.clone();
                changed.push(id.to_string());
                self.affected_schemes(&changed, &i.deleted)
            }
            Err(_) => self.all_schema_ids(),
        };
        self.after_scheme_change(&ids);
        r
    }

    // ── 设置页：候选提示 / 快捷输入 ────────────────────────────────────

    /// 候选提示（长按候选那张卡）的各段及当前开关，顺序即显示顺序。
    pub fn tooltip_sections(&self) -> Vec<TooltipSectionStateInfo> {
        self.core
            .tooltip_sections()
            .into_iter()
            .map(|s| TooltipSectionStateInfo {
                label: s.label,
                title: s.title,
                enabled: s.enabled,
            })
            .collect()
    }

    /// 打开 / 关闭一段候选提示（`label` 取 [`Self::tooltip_sections`] 给的原文）。
    /// 只写盘，生效要另发 `ReloadConfig`。
    pub fn set_tooltip_section_enabled(&self, label: &str, on: bool) -> Result<(), String> {
        self.core.set_tooltip_section_enabled(label, on)
    }

    /// 快捷输入的候选来源（内置 quick_mix 的成员）：当前生效序与出厂序。
    /// 成员有无即开关、顺序即候选优先级；界面行序与保留未知成员的规则在 ArkTS 侧。
    pub fn quick_mix_members(&self) -> QuickMixMembersInfo {
        let m = self.core.quick_mix_members();
        QuickMixMembersInfo {
            found: m.current.is_some(),
            current: m.current.unwrap_or_default(),
            defaults: m.defaults,
        }
    }

    /// 整列写回快捷输入的候选来源（触发键等其余字段不动）。
    /// 只写盘，生效要另发 `ReloadConfig`。
    pub fn set_quick_mix_members(&self, members: &[String]) -> Result<(), String> {
        self.core.set_quick_mix_members(members.to_vec())
    }

    // ── 设置页：输入统计 ───────────────────────────────────────────────

    /// 概览汇总；没有用户库时为 `None`。算法与电脑版设置页同一份。
    pub fn stats_summary(&self) -> Option<StatsSummaryInfo> {
        self.core.stats_summary().map(StatsSummaryInfo::from)
    }

    /// `[from, to]`（`YYYY-MM-DD`，含首尾）每天的字数，缺的日子补零。
    pub fn stats_daily(&self, from: &str, to: &str) -> Vec<DailyTotalInfo> {
        self.core
            .stats_daily(from, to)
            .into_iter()
            .map(DailyTotalInfo::from)
            .collect()
    }

    /// 有统计数据的他机设备号（不含本机）；没有他机统计时为空。
    pub fn stats_devices(&self) -> Vec<String> {
        self.core.stats_devices()
    }

    /// 按设备的概览汇总：`device` 取 `all` / `self` / 设备号，未知设备报错。
    pub fn stats_summary_for(&self, device: &str) -> Result<Option<StatsSummaryInfo>, String> {
        self.core
            .stats_summary_for(device)
            .map(|s| s.map(StatsSummaryInfo::from))
    }

    /// 按设备的每日字数，口径同 [`Self::stats_daily`]。
    pub fn stats_daily_for(
        &self,
        from: &str,
        to: &str,
        device: &str,
    ) -> Result<Vec<DailyTotalInfo>, String> {
        self.core
            .stats_daily_for(from, to, device)
            .map(|v| v.into_iter().map(DailyTotalInfo::from).collect())
    }

    /// 清空全部输入统计。
    pub fn stats_clear(&self) -> Result<(), String> {
        self.core.stats_clear()
    }

    // ── 设置页：词库（用户词）与短语 ───────────────────────────────────
    //
    // 与电脑版设置页「词库」同一份实现（主仓 wind-coordinator 的用户词模块）：拼音码的
    // ü 归一、音节边界求解、数据方案折叠（拼音族共用一个库）都在核心里，这里只做形状转换。

    /// 某方案的用户词一页。`query` 为空列全部（按编码序），否则编码前缀命中在前、
    /// 词条内容 / 编码中段包含在后。
    pub fn user_words(
        &self,
        schema_id: &str,
        query: &str,
        offset: u32,
        limit: u32,
    ) -> UserWordPageInfo {
        let page = self.core.user_words(schema_id, query, offset, limit);
        UserWordPageInfo {
            items: page
                .items
                .into_iter()
                .map(|w| UserWordInfo {
                    code: w.code,
                    text: w.text,
                    weight: w.weight,
                })
                .collect(),
            total: page.total as f64,
        }
    }

    /// 手动加词。拼音码可带空格声明音节切分（`ni hao`）。
    pub fn user_word_add(&self, schema_id: &str, code: &str, text: &str) -> Result<(), String> {
        self.core.user_word_add(schema_id, code, text)
    }

    /// 删一条用户词；`code` 直接传列表里显示的码（带音节空格也行）。
    pub fn user_word_remove(&self, schema_id: &str, code: &str, text: &str) -> Result<(), String> {
        self.core.user_word_remove(schema_id, code, text)
    }

    /// 清空某方案的全部用户词，返回删掉的条数。
    pub fn user_words_clear(&self, schema_id: &str) -> Result<f64, String> {
        self.core.user_words_clear(schema_id).map(|n| n as f64)
    }

    /// 全部命令短语（系统 + 用户，按编码升序）。
    pub fn phrases(&self) -> Vec<PhraseInfo> {
        self.core
            .phrases()
            .into_iter()
            .map(PhraseInfo::from)
            .collect()
    }

    /// 系统短语组（随包在前、用户层在后）。
    pub fn phrase_groups(&self) -> Vec<PhraseGroupInfo> {
        self.core
            .phrase_groups()
            .into_iter()
            .map(|g| PhraseGroupInfo {
                id: g.id,
                label: g.label,
                builtin: g.builtin,
                enabled: g.enabled,
                entries: g.entries,
                off_schemas: g.off_schemas,
                broken: g.broken,
            })
            .collect()
    }

    /// 整组开 / 关一个系统短语组。
    pub fn phrase_group_set_enabled(&self, id: &str, enabled: bool) -> Result<(), String> {
        self.core.phrase_group_set_enabled(id, enabled)
    }

    /// 用户短语分库；第一个是「默认」库（`name` 为空串）。
    pub fn phrase_libs(&self) -> Vec<PhraseLibInfo> {
        self.core
            .phrase_libs()
            .into_iter()
            .map(|l| PhraseLibInfo {
                name: l.name,
                enabled: l.enabled,
                entries: l.entries,
                off_schemas: l.off_schemas,
                broken: l.broken,
            })
            .collect()
    }

    /// 整库开 / 关一个分库（`name` 空串 = 默认库）。
    pub fn phrase_lib_set_enabled(&self, name: &str, enabled: bool) -> Result<(), String> {
        self.core.phrase_lib_set_enabled(name, enabled)
    }

    /// 一个分库的全部条目（默认库的在 `phrases` 里）。
    pub fn phrase_lib_entries(&self, name: &str) -> Result<Vec<PhraseInfo>, String> {
        let list = self.core.phrase_lib_entries(name)?;
        Ok(list.into_iter().map(PhraseInfo::from).collect())
    }

    /// 往分库加一条。
    pub fn phrase_lib_add(&self, name: &str, code: &str, text: &str) -> Result<(), String> {
        self.core.phrase_lib_add(name, code, text)
    }

    /// 从分库删一条。
    pub fn phrase_lib_remove(&self, name: &str, code: &str, text: &str) -> Result<(), String> {
        self.core.phrase_lib_remove(name, code, text)
    }

    /// 开 / 关分库里的一条。
    pub fn phrase_lib_entry_set_enabled(
        &self,
        name: &str,
        code: &str,
        text: &str,
        enabled: bool,
    ) -> Result<(), String> {
        self.core
            .phrase_lib_entry_set_enabled(name, code, text, enabled)
    }

    /// 开 / 关一条短语（出厂关着的系统短语在这里打开）。
    pub fn phrase_set_enabled(&self, code: &str, text: &str, enabled: bool) -> Result<(), String> {
        self.core.phrase_set_enabled(code, text, enabled)
    }

    /// 加一条用户短语。
    pub fn phrase_add(&self, code: &str, text: &str) -> Result<(), String> {
        self.core.phrase_add(code, text)
    }

    /// 删一条用户短语（系统短语删不掉，只能关）。
    pub fn phrase_remove(&self, code: &str, text: &str) -> Result<(), String> {
        self.core.phrase_remove(code, text)
    }

    /// 系统短语开关恢复出厂值，返回改动条数。
    pub fn phrases_restore_defaults(&self) -> Result<f64, String> {
        self.core.phrases_restore_defaults().map(|n| n as f64)
    }

    // ── 联想 ───────────────────────────────────────────────────────────

    /// 用户正在操作联想候选：`true` 暂停联想自动隐藏，`false` 松手后重新计时
    pub fn assoc_hold(&self, hold: bool) {
        self.core.assoc_hold(hold);
    }

    /// 联想学习数据（联想里选过的词 + 学到的「下一词」）的条数，所有方案合计。
    pub fn assoc_history_count(&self) -> f64 {
        self.core.assoc_history_count() as f64
    }

    /// 清空全部方案的联想学习数据，返回删掉的条数。词频、用户词不动。
    pub fn assoc_history_clear(&self) -> Result<f64, String> {
        self.core.assoc_history_clear().map(|n| n as f64)
    }

    /// 个性化落点（「适应我的按键习惯」）已记下的按键数；模型只留最近一段，数到上限不再涨。
    pub fn touch_habit_count(&self) -> f64 {
        self.core.touch_habit_count() as f64
    }

    /// 清空个性化落点，返回清掉的按键数。词库、词频、联想不动。
    pub fn touch_habit_clear(&self) -> Result<f64, String> {
        self.core.touch_habit_clear().map(|n| n as f64)
    }

    // ── 词库备份 / 统计 ────────────────────────────────────────────────

    /// 导出该方案的词库数据（个人词 / 临时词 / 词频 / 候选调整）为 .wdict 文本，与电脑版
    /// 「词库 → 导出」同一格式，电脑版能直接导入。宿主负责写到用户选的文件。
    pub fn dict_export(&self, schema_id: &str) -> Result<String, String> {
        self.core.dict_export(schema_id)
    }

    /// 统计方案的系统词库（条目、码长、重码、字集覆盖），回包为 JSON 文本，形态同电脑版
    /// 「词库统计」（`dict.systemStats`）。O(全表)，ArkTS 侧须在后台线程调用。
    /// 未知方案等 → Err(原因)。
    pub fn dict_stats(&self, schema_id: &str, top_n: u32, refresh: bool) -> Result<String, String> {
        self.core.dict_stats(schema_id, top_n, refresh)
    }

    /// 导入词库文本：.wdict（电脑版 / 本机导出）或 Rime / TSV 词表；`replace` = 先清空再导入。
    /// 文件的引擎类型与方案不一致（五笔词库导入拼音）、只读模式 → Err(原因)。
    pub fn dict_import(
        &self,
        schema_id: &str,
        content: &str,
        replace: bool,
    ) -> Result<DictImportInfo, String> {
        let r = self.core.dict_import(schema_id, content, replace)?;
        Ok(DictImportInfo {
            sections: r
                .sections
                .into_iter()
                .map(|s| DictImportSectionInfo {
                    key: s.key,
                    added: s.added as f64,
                    updated: s.updated as f64,
                    unchanged: s.unchanged as f64,
                    imported: s.imported as f64,
                    skipped: s.skipped as f64,
                    rejected: s.rejected as f64,
                })
                .collect(),
        })
    }
}

// ── 设置页数据类型 ──────────────────────────────────────────────────
//
// N-API 的对象字段没有 u64（会丢精度，napi 不给）：核心里的 u64 计数一律投成 f64，
// ArkTS 侧拿到的是 number；字数 / 条数远小于 2^53，不会失真。

/// 首单元的一种读法：`label` 是左栏显示的文字（双拼下是拼音），`head` 是写进查询的首单元形态
/// （双拼下是击键，回传核心时原样带上）；`orig_len` 是它占原始编码的字节数
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct LeadingReadingInfo {
    pub label: String,
    pub head: String,
    pub orig_len: u32,
    pub selected: bool,
}

/// 候选提示的一段：`label` 是段名原文（开关时回传），`title` 是给人看的名字。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct TooltipSectionStateInfo {
    pub label: String,
    pub title: String,
    pub enabled: bool,
}

/// 快捷输入候选来源。`found = false`：配置里没有 quick_mix 实例（`current` 为空）。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct QuickMixMembersInfo {
    pub found: bool,
    pub current: Vec<String>,
    pub defaults: Vec<String>,
}

/// 一个 emoji 附加模块。`user` = 用户自己放进 `emoji/` 目录的表。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct EmojiModuleInfo {
    pub id: String,
    pub label: String,
    pub description: String,
    pub user: bool,
    pub enabled: bool,
}

/// 方案的一个附加词库。`id` 原样回传给 [`WindCore::set_schema_dict_enabled`]。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct SchemaDictItem {
    pub id: String,
    pub label: String,
    pub description: String,
    pub enabled: bool,
}

/// 方案设置项归哪张卡片（对应 PC 方案设置对话框的 TAB），摊平成 `group` 的取值。
pub const GROUP_BASIC: u32 = 0;
/// 自定义行为：标点态 / 候选排列 / 是否加载短语
pub const GROUP_BEHAVIOR: u32 = 1;
/// 方案覆盖：码表全局配置的方案级覆盖
pub const GROUP_CODE_TABLE: u32 = 2;
/// 辅助码：本方案是否启用
pub const GROUP_AUX_CODE: u32 = 3;
/// 实验性功能：整句输入
pub const GROUP_EXPERIMENTAL: u32 = 4;

/// 方案设置项的值形态，摊平成 `kind` 的取值；值在 FFI 上一律是字符串。
pub const SETTING_BOOL: u32 = 0;
pub const SETTING_INT: u32 = 1;
/// 取值在 `options` 里
pub const SETTING_CHOICE: u32 = 2;

/// 一项方案设置（[`wind_mobile::SchemaSetting`] 的投影）。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct SchemaSettingItem {
    /// 覆盖层点分路径，原样回传给 [`WindCore::set_schema_setting`]
    pub key: String,
    /// `GROUP_*`
    pub group: u32,
    /// `SETTING_*`
    pub kind: u32,
    /// 当前生效值
    pub value: String,
    /// 恢复后的值（方案文件 ⊕ 全局基线）
    pub default_value: String,
    /// 用户覆盖层里有这个键
    pub overridden: bool,
    pub options: Vec<String>,
}

/// 方案信息头 + 设置项。`engine_type` ∈ pinyin / shuangpin / codetable / mixed / english。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct SchemaSettingsInfo {
    pub id: String,
    pub name: String,
    pub engine_type: String,
    pub version: String,
    pub author: String,
    pub description: String,
    pub items: Vec<SchemaSettingItem>,
}

impl From<wind_mobile::SchemaSettings> for SchemaSettingsInfo {
    fn from(s: wind_mobile::SchemaSettings) -> Self {
        use wind_mobile::{SchemaSettingGroup as G, SchemaSettingKind as K};
        Self {
            id: s.id,
            name: s.name,
            engine_type: s.engine_type,
            version: s.version,
            author: s.author,
            description: s.description,
            items: s
                .items
                .into_iter()
                .map(|i| SchemaSettingItem {
                    key: i.key,
                    group: match i.group {
                        G::Basic => GROUP_BASIC,
                        G::Behavior => GROUP_BEHAVIOR,
                        G::CodeTable => GROUP_CODE_TABLE,
                        G::AuxCode => GROUP_AUX_CODE,
                        G::Experimental => GROUP_EXPERIMENTAL,
                    },
                    kind: match i.kind {
                        K::Bool => SETTING_BOOL,
                        K::Int => SETTING_INT,
                        K::Choice => SETTING_CHOICE,
                    },
                    value: i.value,
                    default_value: i.default_value,
                    overridden: i.overridden,
                    options: i.options,
                })
                .collect(),
        }
    }
}

/// 方案的完整设置表单。三张表都是 TOML 文本，顶层键为完整点分键。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct SchemeFormInfo {
    /// 生效值
    pub effective: String,
    /// 方案默认值（恢复默认后的值）
    pub default_values: String,
    /// 方案文件改过的项在类型内置默认里的值
    pub builtin: String,
    /// 混输：`[主成员, 次成员]`；其它方案为空
    pub members: Vec<String>,
}

/// 表单的一项写入（值是摊平的 [`ConfigValue`]）。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct SchemeFormSet {
    pub key: String,
    pub value: ConfigValue,
}

/// 统计概览（[`wind_mobile::StatsSummary`] 的投影）。速度单位：字 / 分钟。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct StatsSummaryInfo {
    pub today_chars: u32,
    pub today_chinese: u32,
    pub today_english: u32,
    pub total_chars: f64,
    pub active_days: f64,
    pub daily_avg: f64,
    pub streak_current: u32,
    pub streak_max: u32,
    pub week_chars: f64,
    pub month_chars: f64,
    pub max_day_chars: u32,
    pub max_day_date: String,
    pub avg_code_len: f64,
    pub first_select_rate: f64,
    pub today_speed: u32,
    pub overall_speed: u32,
    pub max_speed: u32,
}

impl From<wind_mobile::StatsSummary> for StatsSummaryInfo {
    fn from(s: wind_mobile::StatsSummary) -> Self {
        Self {
            today_chars: s.today_chars,
            today_chinese: s.today_chinese,
            today_english: s.today_english,
            total_chars: s.total_chars as f64,
            active_days: s.active_days as f64,
            daily_avg: s.daily_avg as f64,
            streak_current: s.streak_current,
            streak_max: s.streak_max,
            week_chars: s.week_chars as f64,
            month_chars: s.month_chars as f64,
            max_day_chars: s.max_day_chars,
            max_day_date: s.max_day_date,
            avg_code_len: s.avg_code_len,
            first_select_rate: s.first_select_rate,
            today_speed: s.today_speed,
            overall_speed: s.overall_speed,
            max_speed: s.max_speed,
        }
    }
}

/// 某一天的输入字数。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct DailyTotalInfo {
    /// `YYYY-MM-DD`
    pub date: String,
    pub total: u32,
    pub chinese: u32,
    pub english: u32,
}

impl From<wind_mobile::DailyTotal> for DailyTotalInfo {
    fn from(d: wind_mobile::DailyTotal) -> Self {
        Self {
            date: d.date,
            total: d.total,
            chinese: d.chinese,
            english: d.english,
        }
    }
}

/// 一条用户词。`code` 是显示码：拼音带音节空格（`ni hao`），码表原样。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct UserWordInfo {
    pub code: String,
    pub text: String,
    pub weight: i32,
}

/// 用户词的一页与命中总数。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct UserWordPageInfo {
    pub items: Vec<UserWordInfo>,
    pub total: f64,
}

/// 一条命令短语：系统短语只能开关，用户短语可删。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct PhraseInfo {
    pub code: String,
    pub text: String,
    pub enabled: bool,
    pub is_system: bool,
    /// 候选上显示的样子（日期按此刻展开、组展开成前几项）；求值落空为空串
    pub preview: String,
    /// 所属系统短语组的 id；用户短语为空串
    pub group: String,
}

impl From<wind_mobile::Phrase> for PhraseInfo {
    fn from(p: wind_mobile::Phrase) -> Self {
        Self {
            code: p.code,
            text: p.text,
            enabled: p.enabled,
            is_system: p.is_system,
            preview: p.preview,
            group: p.group,
        }
    }
}

/// 一个系统短语组：只读，可整组开关。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct PhraseGroupInfo {
    pub id: String,
    pub label: String,
    /// 随包自带；否则是用户装的或同步来的
    pub builtin: bool,
    pub enabled: bool,
    pub entries: u32,
    /// 不生效的方案 id
    pub off_schemas: Vec<String>,
    /// 文件读不了或解析失败
    pub broken: bool,
}

/// 一个用户短语分库；`name` 为空串的是「默认」库。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct PhraseLibInfo {
    pub name: String,
    pub enabled: bool,
    pub entries: u32,
    /// 不生效的方案 id
    pub off_schemas: Vec<String>,
    /// 文件读不了或解析失败
    pub broken: bool,
}

/// 词库导入结果的一段。用户词段（`userWords`）看 added / updated / unchanged，其余段看 imported；
/// skipped 是未导入的总数，rejected 是其中被拼音准入判为不合法的。
#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct DictImportSectionInfo {
    pub key: String,
    pub added: f64,
    pub updated: f64,
    pub unchanged: f64,
    pub imported: f64,
    pub skipped: f64,
    pub rejected: f64,
}

#[cfg_attr(target_env = "ohos", napi_attr(object))]
#[derive(Debug, Clone)]
pub struct DictImportInfo {
    pub sections: Vec<DictImportSectionInfo>,
}
