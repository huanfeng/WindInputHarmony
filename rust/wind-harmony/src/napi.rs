//! N-API 包装（仅鸿蒙目标编译）：把 [`crate::WindCore`] 逐个方法转发给 ArkTS。
//!
//! 只做三件事：参数 / 返回值的类型转换（`String` ↔ `&str`、`Result<_, String>` → JS 异常）、
//! 反向通道接 `ThreadsafeFunction`、日志初始化。**不放任何逻辑**——逻辑在 host 上测不到。
//!
//! 方法名由 napi 宏转成 camelCase（`key_down` → `keyDown`），对象字段同理
//! （`preedit_caret` → `preeditCaret`）。ArkTS 侧声明手写在
//! `entry/src/main/cpp/types/libwind_harmony/index.d.ts`，改这里必须同步改它。

use std::sync::Arc;

use napi_derive_ohos::napi;
use napi_ohos::bindgen_prelude::{Result, Unknown};
use napi_ohos::threadsafe_function::{ThreadsafeFunction, ThreadsafeFunctionCallMode};
use napi_ohos::{Error, Status};

use crate::{
    CandidateMenuItemInfo, CandidateTooltipInfo, CandidateUpdate, CandidateWindow, ConfigField,
    ConfigValue, EngineCommand, InputStatus, InstalledSchemaInfo, KeyResult, LayoutInfo, PressKey,
    SchemaInfo, UiEventListener, WindCore,
};

/// 反向通道的一条事件。`kind`：0=候选帧 1=隐藏候选 2=状态 3=提示，只填对应字段。
#[napi(object)]
pub struct UiEvent {
    pub kind: u32,
    pub candidates: Option<CandidateUpdate>,
    pub status: Option<InputStatus>,
    pub text: Option<String>,
}

type Listener = ThreadsafeFunction<UiEvent, Unknown<'static>, UiEvent, Status, false>;

/// 泵线程 → JS 线程。NonBlocking：JS 线程忙时排队而不是卡住核心的泵。
struct TsfnListener(Listener);

impl TsfnListener {
    fn send(&self, ev: UiEvent) {
        let status = self.0.call(ev, ThreadsafeFunctionCallMode::NonBlocking);
        if status != Status::Ok {
            tracing::warn!(?status, "UI 事件投递失败");
        }
    }
}

impl UiEventListener for TsfnListener {
    fn on_candidates(&self, update: CandidateUpdate) {
        self.send(UiEvent {
            kind: 0,
            candidates: Some(update),
            status: None,
            text: None,
        });
    }

    fn on_hide_candidates(&self) {
        self.send(UiEvent {
            kind: 1,
            candidates: None,
            status: None,
            text: None,
        });
    }

    fn on_status(&self, status: InputStatus) {
        self.send(UiEvent {
            kind: 2,
            candidates: None,
            status: Some(status),
            text: None,
        });
    }

    fn on_toast(&self, text: String) {
        self.send(UiEvent {
            kind: 3,
            candidates: None,
            status: None,
            text: Some(text),
        });
    }
}

fn rejected(reason: String) -> Error {
    Error::new(Status::GenericFailure, reason)
}

/// 初始化 Rust 日志 → hilog（tag `WindRust`）。重复调用无害。
#[napi]
pub fn init_logging(filter: String) {
    crate::hilog::init(&filter);
}

#[napi(js_name = "WindCore")]
pub struct JsWindCore {
    inner: WindCore,
}

#[napi]
impl JsWindCore {
    #[napi(constructor)]
    pub fn new(
        data_dir: String,
        user_root: String,
        local_root: String,
        schema: String,
        listener: Listener,
    ) -> Self {
        Self {
            inner: WindCore::new(
                &data_dir,
                &user_root,
                &local_root,
                &schema,
                Arc::new(TsfnListener(listener)),
            ),
        }
    }

    #[napi]
    pub fn key_down(&self, vk: u32, modifiers: u32) -> KeyResult {
        self.inner.key_down(vk, modifiers)
    }

    #[napi]
    pub fn press(&self, key: PressKey, source: u32) -> KeyResult {
        self.inner.press(&key, source)
    }

    #[napi]
    pub fn press_literal(&self, text: String) -> KeyResult {
        self.inner.press_literal(&text)
    }

    #[napi]
    pub fn set_auto_space(&self, on: bool) {
        self.inner.set_auto_space(on);
    }

    #[napi]
    pub fn focus_gained(&self) {
        self.inner.focus_gained();
    }

    #[napi]
    pub fn focus_lost(&self) {
        self.inner.focus_lost();
    }

    #[napi]
    pub fn set_preceding_text(&self, text: String) {
        self.inner.set_preceding_text(text);
    }

    #[napi]
    pub fn set_learning_suspended(&self, on: bool) {
        self.inner.set_learning_suspended(on);
    }

    #[napi]
    pub fn run_command(&self, cmd: EngineCommand) -> bool {
        self.inner.run_command(&cmd)
    }

    #[napi]
    pub fn schemas(&self) -> Vec<SchemaInfo> {
        self.inner.schemas()
    }

    #[napi]
    pub fn separator_key(&self) -> Option<String> {
        self.inner.separator_key()
    }

    #[napi]
    pub fn candidates(&self, offset: u32, limit: u32) -> CandidateWindow {
        self.inner.candidates(offset, limit)
    }

    #[napi]
    pub fn candidates_with_comments(&self, offset: u32, limit: u32) -> CandidateWindow {
        self.inner.candidates_with_comments(offset, limit)
    }

    #[napi]
    pub fn select_candidate(&self, index: u32) -> KeyResult {
        self.inner.select_candidate(index)
    }

    #[napi]
    pub fn select_candidate_plain(&self, index: u32) -> KeyResult {
        self.inner.select_candidate_plain(index)
    }

    #[napi]
    pub fn candidate_menu(&self, index: u32) -> Vec<CandidateMenuItemInfo> {
        self.inner.candidate_menu(index)
    }

    #[napi]
    pub fn candidate_tooltip(&self, index: u32) -> Vec<CandidateTooltipInfo> {
        self.inner.candidate_tooltip(index)
    }

    #[napi]
    pub fn candidate_menu_run(&self, index: u32, action: String) -> bool {
        self.inner.candidate_menu_run(index, &action)
    }

    #[napi]
    pub fn shuangpin_layouts(&self) -> Vec<LayoutInfo> {
        self.inner.shuangpin_layouts()
    }

    #[napi]
    pub fn config_snapshot(&self) -> String {
        self.inner.config_snapshot()
    }

    #[napi]
    pub fn config_defaults(&self) -> String {
        self.inner.config_defaults()
    }

    #[napi]
    pub fn config_registry(&self) -> Vec<ConfigField> {
        self.inner.config_registry()
    }

    #[napi]
    pub fn config_set(&self, key: String, value: ConfigValue) -> Result<()> {
        self.inner.config_set(&key, &value).map_err(rejected)
    }

    #[napi]
    pub fn installed_schemas(&self) -> Vec<InstalledSchemaInfo> {
        self.inner.installed_schemas()
    }

    #[napi]
    pub fn set_schema_enabled(&self, id: String, on: bool) -> Result<()> {
        self.inner.set_schema_enabled(&id, on).map_err(rejected)
    }

    #[napi]
    pub fn set_schema_order(&self, order: Vec<String>) -> Result<()> {
        self.inner.set_schema_order(&order).map_err(rejected)
    }
}
