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

use std::path::Path;
use std::sync::Arc;

use wind_mobile::{
    CandidateFrame, CandidateWindow as CoreCandidateWindow, EditOp as CoreEditOp,
    InputStatus as CoreStatus, KeyOutcome, KeySource as CoreKeySource, LayoutEntry, MobileCommand,
    MobileCore, MobileEventSink, PressKey as CorePressKey, SchemaEntry,
    TextSegment as CoreTextSegment,
};

#[cfg(target_env = "ohos")]
mod hilog;
#[cfg(target_env = "ohos")]
pub mod napi;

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
    fn on_toast(&self, text: String);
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

    fn on_toast(&self, text: String) {
        self.0.on_toast(text);
    }
}

// ── 会话 ────────────────────────────────────────────────────────────

/// 输入法核心会话：一个实例对应一个 InputMethodExtensionAbility 生命周期。
pub struct WindCore {
    core: Arc<MobileCore>,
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
        Self { core }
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

    /// 「原样上屏」键：文本缓冲模式下进缓冲，否则 `consumed=false` 由宿主上屏。
    pub fn press_literal(&self, text: &str) -> KeyResult {
        self.core.press_literal(text).into()
    }

    pub fn set_auto_space(&self, on: bool) {
        self.core.set_auto_space(on);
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
        self.core
            .installed_schemas()
            .into_iter()
            .map(|s| InstalledSchemaInfo {
                id: s.id,
                name: s.name,
                enabled: s.enabled,
                locked: s.locked,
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
}
