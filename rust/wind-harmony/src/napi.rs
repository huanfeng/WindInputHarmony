//! N-API 包装（仅鸿蒙目标编译）：把 [`crate::WindCore`] 逐个方法转发给 ArkTS。
//!
//! 只做三件事：参数 / 返回值的类型转换（`String` ↔ `&str`、`Result<_, String>` → JS 异常）、
//! 反向通道接 `ThreadsafeFunction`、日志初始化。**不放任何逻辑**——逻辑在 host 上测不到。
//!
//! 方法名由 napi 宏转成 camelCase（`key_down` → `keyDown`），对象字段同理
//! （`preedit_caret` → `preeditCaret`）。ArkTS 侧声明手写在
//! `entry/src/main/cpp/types/libwind_harmony/index.d.ts`，改这里必须同步改它。

use std::cell::Cell;
use std::rc::Rc;
use std::sync::Arc;

use napi_derive_ohos::napi;
use napi_ohos::bindgen_prelude::{
    AsyncTask, FnArgs, FunctionRef, Result, ToNapiValue, TypeName, Uint8Array, Uint8ClampedArray,
    Unknown,
};
use napi_ohos::threadsafe_function::{ThreadsafeFunction, ThreadsafeFunctionCallMode};
use napi_ohos::{Env, Task};
use napi_ohos::{Error, Status};
use wind_mobile::candidate_window::canvas::Canvas;

use crate::desktop_candidate::{DesktopCandidateRenderer, Glyphs};
use crate::{
    CandidateMenuItemInfo, CandidateTooltipInfo, CandidateUpdate, CandidateWindow, ConfigField,
    ConfigValue, DailyTotalInfo, DictImportInfo, EmojiModuleInfo, EngineCommand, InputStatus,
    InstalledSchemaInfo, KeyResult, LayoutInfo, LeadingReadingInfo, NoticeKind, PhraseGroupInfo,
    PhraseInfo, PhraseLibInfo, PressKey, QuickMixMembersInfo, SchemaDictItem, SchemaInfo,
    SchemaSettingsInfo, SchemeDeleteInfo, SchemeFormInfo, SchemeFormSet, SchemeImportInfo,
    SchemePreviewInfo, StatsSummaryInfo, SyncHandle, TooltipSectionStateInfo, TouchKey,
    UiEventListener, UserWordPageInfo, WindCore,
};
use crate::{ClipEvent, ClipListener, ShareFileResult, SharePeer, ShareResult};

/// 反向通道的一条事件。`kind`：0=候选帧 1=隐藏候选 2=状态 3=提示，只填对应字段。
/// `notice_kind`（仅提示）：0=当前输入状态 1=一般 2=成功 3=出错。
#[napi(object)]
pub struct UiEvent {
    pub kind: u32,
    pub candidates: Option<CandidateUpdate>,
    pub status: Option<InputStatus>,
    pub text: Option<String>,
    pub notice_kind: Option<u32>,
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
            notice_kind: None,
        });
    }

    fn on_hide_candidates(&self) {
        self.send(UiEvent {
            kind: 1,
            candidates: None,
            status: None,
            text: None,
            notice_kind: None,
        });
    }

    fn on_status(&self, status: InputStatus) {
        self.send(UiEvent {
            kind: 2,
            candidates: None,
            status: Some(status),
            text: None,
            notice_kind: None,
        });
    }

    fn on_notice(&self, kind: NoticeKind, text: String) {
        self.send(UiEvent {
            kind: 3,
            candidates: None,
            status: None,
            text: Some(text),
            notice_kind: Some(match kind {
                NoticeKind::Status => 0,
                NoticeKind::Info => 1,
                NoticeKind::Success => 2,
                NoticeKind::Error => 3,
            }),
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

/// TOML 文本 → JSON 文本（ArkTS 侧 `JSON.parse` 后按 common/Toml.ets 读取）。语法错抛 Error。
#[napi]
pub fn toml_to_json(text: String) -> Result<String> {
    crate::toml_text::toml_to_json(&text).map_err(rejected)
}

#[napi(js_name = "WindCore")]
pub struct JsWindCore {
    // Arc：异步命令（runCommandAsync）要把核心带进工作线程，与 JS 线程并用（核心本身 Send + Sync）
    inner: Arc<WindCore>,
}

/// 异步构造核心：在工作线程（深栈）里建，完成后在 JS 线程交出 `WindCore` 实例。
///
/// 首次构造含三层配置加载与词库编译，同步做会卡住面板首帧（安卓注释实测主线程做会 ANR）。
/// 同安卓 `DeferredSession`：构造期间宿主照常收键，按「核心未就绪」直通处理。
pub struct CreateCoreTask {
    args: Option<(String, String, String, String, Listener)>,
}

impl Task for CreateCoreTask {
    type Output = WindCore;
    type JsValue = JsWindCore;

    fn compute(&mut self) -> Result<WindCore> {
        let (data_dir, user_root, local_root, schema, listener) = self
            .args
            .take()
            .ok_or_else(|| rejected("createWindCore 重复执行".into()))?;
        Ok(crate::with_core_stack(move || {
            WindCore::new(
                &data_dir,
                &user_root,
                &local_root,
                &schema,
                Arc::new(TsfnListener(listener)),
            )
        }))
    }

    fn resolve(&mut self, _env: Env, output: WindCore) -> Result<JsWindCore> {
        Ok(JsWindCore {
            inner: Arc::new(output),
        })
    }
}

/// `createWindCore(...)`：`Promise<WindCore>`，参数同构造函数。
#[napi(ts_return_type = "Promise<WindCore>")]
pub fn create_wind_core(
    data_dir: String,
    user_root: String,
    local_root: String,
    schema: String,
    listener: Listener,
) -> AsyncTask<CreateCoreTask> {
    AsyncTask::new(CreateCoreTask {
        args: Some((data_dir, user_root, local_root, schema, listener)),
    })
}

/// 可能现编词库的命令（切方案、切英文、重载配置、换双拼布局）在工作线程（深栈）里跑，
/// 同安卓 `wind-core-switch` 单线程队列；调用方（ArkTS 会话层）负责串行与「忙」状态。
pub struct RunCommandTask {
    core: Arc<WindCore>,
    cmd: Option<EngineCommand>,
}

impl Task for RunCommandTask {
    type Output = bool;
    type JsValue = bool;

    fn compute(&mut self) -> Result<bool> {
        let cmd = self
            .cmd
            .take()
            .ok_or_else(|| rejected("runCommandAsync 重复执行".into()))?;
        let core = self.core.clone();
        Ok(crate::with_core_stack(move || core.run_command(&cmd)))
    }

    fn resolve(&mut self, _env: Env, output: bool) -> Result<bool> {
        Ok(output)
    }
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
            inner: Arc::new(WindCore::new(
                &data_dir,
                &user_root,
                &local_root,
                &schema,
                Arc::new(TsfnListener(listener)),
            )),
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
    pub fn press_at(&self, key: PressKey, source: u32, x: f64, y: f64) -> KeyResult {
        self.inner.press_at(&key, source, x, y)
    }

    #[napi]
    pub fn set_key_geometry(&self, keys: Vec<TouchKey>) {
        self.inner.set_key_geometry(&keys);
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
    pub fn set_touch_key_bindings(&self, spec: String) {
        self.inner.set_touch_key_bindings(&spec);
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
    pub fn cursor_moved(&self, before: String, after: String, selection: bool) -> bool {
        self.inner.cursor_moved(before, after, selection)
    }

    #[napi]
    pub fn set_learning_suspended(&self, on: bool) {
        self.inner.set_learning_suspended(on);
    }

    #[napi]
    pub fn run_command(&self, cmd: EngineCommand) -> bool {
        self.inner.run_command(&cmd)
    }

    /// 同 `runCommand`，在深栈工作线程里执行，返回 `Promise<boolean>`（见 [`RunCommandTask`]）。
    #[napi(ts_return_type = "Promise<boolean>")]
    pub fn run_command_async(&self, cmd: EngineCommand) -> AsyncTask<RunCommandTask> {
        AsyncTask::new(RunCommandTask {
            core: self.inner.clone(),
            cmd: Some(cmd),
        })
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
    pub fn page_candidates(&self, with_comments: bool) -> CandidateWindow {
        self.inner.page_candidates(with_comments)
    }

    #[napi]
    pub fn page_click(&self, down: bool) {
        self.inner.page_click(down)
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
    pub fn chaizi_font(&self) -> Option<String> {
        self.inner.chaizi_font()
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

    // ── 九宫格 / 触摸键盘 ──

    #[napi]
    pub fn set_keypad(&self, on: bool) -> KeyResult {
        self.inner.set_keypad(on)
    }

    #[napi]
    pub fn keypad_supported(&self, schema_id: String) -> bool {
        self.inner.keypad_supported(&schema_id)
    }

    #[napi]
    pub fn keypad_active(&self) -> bool {
        self.inner.keypad_active()
    }

    #[napi]
    pub fn set_touch_quick_trigger(&self, on: bool) {
        self.inner.set_touch_quick_trigger(on);
    }

    #[napi]
    pub fn leading_readings(&self) -> Vec<LeadingReadingInfo> {
        self.inner.leading_readings()
    }

    #[napi]
    pub fn set_leading_reading(&self, head: String, orig_len: u32) -> Option<KeyResult> {
        self.inner.set_leading_reading(&head, orig_len)
    }

    // ── 附加词库 / 方案设置 / 表单 ──

    #[napi]
    pub fn schema_dicts(&self, schema_id: String) -> Vec<SchemaDictItem> {
        self.inner.schema_dicts(&schema_id)
    }

    #[napi]
    pub fn set_schema_dict_enabled(
        &self,
        schema_id: String,
        dict_id: String,
        on: bool,
    ) -> Result<()> {
        self.inner
            .set_schema_dict_enabled(&schema_id, &dict_id, on)
            .map_err(rejected)
    }

    #[napi]
    pub fn schema_settings(&self, schema_id: String) -> Result<SchemaSettingsInfo> {
        self.inner.schema_settings(&schema_id).map_err(rejected)
    }

    #[napi]
    pub fn set_schema_setting(&self, schema_id: String, key: String, value: String) -> Result<()> {
        self.inner
            .set_schema_setting(&schema_id, &key, &value)
            .map_err(rejected)
    }

    #[napi]
    pub fn reset_schema_setting(&self, schema_id: String, key: String) -> Result<()> {
        self.inner
            .reset_schema_setting(&schema_id, &key)
            .map_err(rejected)
    }

    #[napi]
    pub fn reset_schema_settings(&self, schema_id: String) -> Result<()> {
        self.inner
            .reset_schema_settings(&schema_id)
            .map_err(rejected)
    }

    #[napi]
    pub fn scheme_form(&self, schema_id: String) -> Result<SchemeFormInfo> {
        self.inner.scheme_form(&schema_id).map_err(rejected)
    }

    #[napi]
    pub fn apply_scheme_form(
        &self,
        schema_id: String,
        sets: Vec<SchemeFormSet>,
        resets: Vec<String>,
    ) -> Result<()> {
        self.inner
            .apply_scheme_form(&schema_id, &sets, &resets)
            .map_err(rejected)
    }

    #[napi]
    pub fn emoji_modules(&self) -> Vec<EmojiModuleInfo> {
        self.inner.emoji_modules()
    }

    #[napi]
    pub fn set_emoji_module(&self, id: String, on: bool) -> Result<()> {
        self.inner.set_emoji_module(&id, on).map_err(rejected)
    }

    // ── 方案包导入 / 删除 ──

    #[napi]
    pub fn scheme_preview(&self, path: String) -> Result<SchemePreviewInfo> {
        self.inner.scheme_preview(&path).map_err(rejected)
    }

    #[napi]
    pub fn scheme_import(&self, path: String, replace: bool) -> Result<SchemeImportInfo> {
        self.inner.scheme_import(&path, replace).map_err(rejected)
    }

    #[napi]
    pub fn scheme_delete(&self, id: String) -> Result<SchemeDeleteInfo> {
        self.inner.scheme_delete(&id).map_err(rejected)
    }

    // ── 候选提示 / 快捷输入 ──

    #[napi]
    pub fn tooltip_sections(&self) -> Vec<TooltipSectionStateInfo> {
        self.inner.tooltip_sections()
    }

    #[napi]
    pub fn set_tooltip_section_enabled(&self, label: String, on: bool) -> Result<()> {
        self.inner
            .set_tooltip_section_enabled(&label, on)
            .map_err(rejected)
    }

    #[napi]
    pub fn quick_mix_members(&self) -> QuickMixMembersInfo {
        self.inner.quick_mix_members()
    }

    #[napi]
    pub fn set_quick_mix_members(&self, members: Vec<String>) -> Result<()> {
        self.inner.set_quick_mix_members(&members).map_err(rejected)
    }

    // ── 输入统计 ──

    #[napi]
    pub fn stats_summary(&self) -> Option<StatsSummaryInfo> {
        self.inner.stats_summary()
    }

    #[napi]
    pub fn stats_daily(&self, from: String, to: String) -> Vec<DailyTotalInfo> {
        self.inner.stats_daily(&from, &to)
    }

    #[napi]
    pub fn stats_devices(&self) -> Vec<String> {
        self.inner.stats_devices()
    }

    #[napi]
    pub fn stats_summary_for(&self, device: String) -> Result<Option<StatsSummaryInfo>> {
        self.inner.stats_summary_for(&device).map_err(rejected)
    }

    #[napi]
    pub fn stats_daily_for(
        &self,
        from: String,
        to: String,
        device: String,
    ) -> Result<Vec<DailyTotalInfo>> {
        self.inner
            .stats_daily_for(&from, &to, &device)
            .map_err(rejected)
    }

    #[napi]
    pub fn stats_clear(&self) -> Result<()> {
        self.inner.stats_clear().map_err(rejected)
    }

    // ── 词库（用户词）与短语 ──

    #[napi]
    pub fn user_words(
        &self,
        schema_id: String,
        query: String,
        offset: u32,
        limit: u32,
    ) -> UserWordPageInfo {
        self.inner.user_words(&schema_id, &query, offset, limit)
    }

    #[napi]
    pub fn user_word_add(&self, schema_id: String, code: String, text: String) -> Result<()> {
        self.inner
            .user_word_add(&schema_id, &code, &text)
            .map_err(rejected)
    }

    #[napi]
    pub fn user_word_remove(&self, schema_id: String, code: String, text: String) -> Result<()> {
        self.inner
            .user_word_remove(&schema_id, &code, &text)
            .map_err(rejected)
    }

    #[napi]
    pub fn user_words_clear(&self, schema_id: String) -> Result<f64> {
        self.inner.user_words_clear(&schema_id).map_err(rejected)
    }

    #[napi]
    pub fn phrases(&self) -> Vec<PhraseInfo> {
        self.inner.phrases()
    }

    #[napi]
    pub fn phrase_groups(&self) -> Vec<PhraseGroupInfo> {
        self.inner.phrase_groups()
    }

    #[napi]
    pub fn phrase_group_set_enabled(&self, id: String, enabled: bool) -> Result<()> {
        self.inner
            .phrase_group_set_enabled(&id, enabled)
            .map_err(rejected)
    }

    #[napi]
    pub fn phrase_libs(&self) -> Vec<PhraseLibInfo> {
        self.inner.phrase_libs()
    }

    #[napi]
    pub fn phrase_lib_set_enabled(&self, name: String, enabled: bool) -> Result<()> {
        self.inner
            .phrase_lib_set_enabled(&name, enabled)
            .map_err(rejected)
    }

    #[napi]
    pub fn phrase_lib_entries(&self, name: String) -> Result<Vec<PhraseInfo>> {
        self.inner.phrase_lib_entries(&name).map_err(rejected)
    }

    #[napi]
    pub fn phrase_lib_add(&self, name: String, code: String, text: String) -> Result<()> {
        self.inner
            .phrase_lib_add(&name, &code, &text)
            .map_err(rejected)
    }

    #[napi]
    pub fn phrase_lib_remove(&self, name: String, code: String, text: String) -> Result<()> {
        self.inner
            .phrase_lib_remove(&name, &code, &text)
            .map_err(rejected)
    }

    #[napi]
    pub fn phrase_lib_entry_set_enabled(
        &self,
        name: String,
        code: String,
        text: String,
        enabled: bool,
    ) -> Result<()> {
        self.inner
            .phrase_lib_entry_set_enabled(&name, &code, &text, enabled)
            .map_err(rejected)
    }

    #[napi]
    pub fn phrase_set_enabled(&self, code: String, text: String, enabled: bool) -> Result<()> {
        self.inner
            .phrase_set_enabled(&code, &text, enabled)
            .map_err(rejected)
    }

    #[napi]
    pub fn phrase_add(&self, code: String, text: String) -> Result<()> {
        self.inner.phrase_add(&code, &text).map_err(rejected)
    }

    #[napi]
    pub fn phrase_remove(&self, code: String, text: String) -> Result<()> {
        self.inner.phrase_remove(&code, &text).map_err(rejected)
    }

    #[napi]
    pub fn phrases_restore_defaults(&self) -> Result<f64> {
        self.inner.phrases_restore_defaults().map_err(rejected)
    }

    // ── 联想 ──

    #[napi]
    pub fn assoc_hold(&self, hold: bool) {
        self.inner.assoc_hold(hold);
    }

    #[napi]
    pub fn assoc_history_count(&self) -> f64 {
        self.inner.assoc_history_count()
    }

    #[napi]
    pub fn assoc_history_clear(&self) -> Result<f64> {
        self.inner.assoc_history_clear().map_err(rejected)
    }

    #[napi]
    pub fn touch_habit_count(&self) -> f64 {
        self.inner.touch_habit_count()
    }

    #[napi]
    pub fn touch_habit_clear(&self) -> Result<f64> {
        self.inner.touch_habit_clear().map_err(rejected)
    }

    // ── 词库备份 / 统计 ──

    #[napi]
    pub fn dict_export(&self, schema_id: String) -> Result<String> {
        self.inner.dict_export(&schema_id).map_err(rejected)
    }

    #[napi]
    pub fn dict_stats(&self, schema_id: String, top_n: u32, refresh: bool) -> Result<String> {
        self.inner
            .dict_stats(&schema_id, top_n, refresh)
            .map_err(rejected)
    }

    #[napi]
    pub fn dict_import(
        &self,
        schema_id: String,
        content: String,
        replace: bool,
    ) -> Result<DictImportInfo> {
        self.inner
            .dict_import(&schema_id, &content, replace)
            .map_err(rejected)
    }
}

/// 同步命令在工作线程里等回执：输入法进程的 ArkTS 线程同时在处理按键，不能被 `command` 阻塞最长 60 秒。
/// 回执可能含密钥（`export_key`），不记日志。
pub struct SyncCommandTask {
    handle: SyncHandle,
    args: Option<(String, String)>,
}

impl Task for SyncCommandTask {
    type Output = String;
    type JsValue = String;

    fn compute(&mut self) -> Result<String> {
        let (op, args_json) = self
            .args
            .take()
            .ok_or_else(|| rejected("commandAsync 重复执行".into()))?;
        self.handle.command(&op, &args_json).map_err(rejected)
    }

    fn resolve(&mut self, _env: Env, output: String) -> Result<String> {
        Ok(output)
    }
}

/// 局域网剪贴板与互传的一条事件；各字段含义见 [`crate::ClipEvent`]。
#[napi(object, js_name = "ClipEvent")]
pub struct JsClipEvent {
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
    pub ask: u32,
    pub data: Uint8Array,
}

impl From<ClipEvent> for JsClipEvent {
    fn from(e: ClipEvent) -> Self {
        Self {
            kind: e.kind,
            id: e.id,
            from: e.from,
            text: e.text,
            name: e.name,
            size: e.size,
            done: e.done,
            expires_at_ms: e.expires_at_ms,
            code: e.code,
            flag: e.flag,
            outgoing: e.outgoing,
            ask: e.ask,
            data: Uint8Array::new(e.data),
        }
    }
}

type ClipTsfn = ThreadsafeFunction<JsClipEvent, Unknown<'static>, JsClipEvent, Status, false>;

struct TsfnClipListener(ClipTsfn);

impl ClipListener for TsfnClipListener {
    fn on_event(&self, ev: ClipEvent) {
        let status = self
            .0
            .call(ev.into(), ThreadsafeFunctionCallMode::NonBlocking);
        if status != Status::Ok {
            tracing::warn!(?status, "剪贴板事件投递失败");
        }
    }
}

/// 在工作线程上跑一段会阻塞的调用，JS 侧拿到 Promise。
pub struct Job<T: Send + 'static>(Option<Box<dyn FnOnce() -> Result<T> + Send>>);

impl<T: Send + 'static> Job<T> {
    fn task(f: impl FnOnce() -> Result<T> + Send + 'static) -> AsyncTask<Self>
    where
        T: ToNapiValue + TypeName,
    {
        AsyncTask::new(Self(Some(Box::new(f))))
    }
}

impl<T: Send + 'static + ToNapiValue + TypeName> Task for Job<T> {
    type Output = T;
    type JsValue = T;

    fn compute(&mut self) -> Result<T> {
        let f = self
            .0
            .take()
            .ok_or_else(|| rejected("任务重复执行".into()))?;
        f()
    }

    fn resolve(&mut self, _env: Env, output: T) -> Result<T> {
        Ok(output)
    }
}

/// 数据同步句柄（JS 侧 `WindSync`），与 `WindCore` 同生命周期。
#[napi(js_name = "WindSync")]
pub struct JsWindSync {
    inner: SyncHandle,
}

#[napi]
impl JsWindSync {
    #[napi(constructor)]
    pub fn new(
        core: &JsWindCore,
        user_dir: String,
        state_dir: String,
        device_name: String,
        device_model: String,
        desktop: bool,
        receive_dir: String,
    ) -> Self {
        Self {
            inner: SyncHandle::new(
                &core.inner,
                &user_dir,
                &state_dir,
                &device_name,
                &device_model,
                desktop,
                &receive_dir,
            ),
        }
    }

    #[napi]
    pub fn get_settings(&self) -> String {
        self.inner.get_settings()
    }

    #[napi]
    pub fn set_settings(&self, json: String) -> Result<String> {
        self.inner.set_settings(&json).map_err(rejected)
    }

    #[napi]
    pub fn status(&self) -> String {
        self.inner.status()
    }

    /// 阻塞至有回执（最多 60 秒）：ArkTS 侧必须放到 TaskPool / Worker，别在 UI 线程调。
    #[napi]
    pub fn command(&self, op: String, args_json: String) -> Result<String> {
        self.inner.command(&op, &args_json).map_err(rejected)
    }

    /// 同 `command`，在工作线程里等回执，返回 `Promise<string>`（见 [`SyncCommandTask`]）。
    #[napi(ts_return_type = "Promise<string>")]
    pub fn command_async(&self, op: String, args_json: String) -> AsyncTask<SyncCommandTask> {
        AsyncTask::new(SyncCommandTask {
            handle: self.inner.clone(),
            args: Some((op, args_json)),
        })
    }

    #[napi]
    pub fn sync_if_due(&self, min_interval_secs: f64) -> bool {
        self.inner.sync_if_due(min_interval_secs)
    }

    // ── 局域网剪贴板与互传 ──

    #[napi(ts_args_type = "listener: (event: ClipEvent) => void")]
    pub fn set_clip_listener(&self, listener: ClipTsfn) {
        self.inner
            .set_clip_listener(Arc::new(TsfnClipListener(listener)));
    }

    #[napi]
    pub fn clip_reply(&self, ask: u32, ok: bool) {
        self.inner.clip_reply(ask, ok);
    }

    #[napi]
    pub fn clip_start(&self) {
        self.inner.clip_start();
    }

    #[napi]
    pub fn clip_stop(&self) {
        self.inner.clip_stop();
    }

    #[napi]
    pub fn clip_share_session_start(&self) {
        self.inner.clip_share_session_start();
    }

    #[napi]
    pub fn clip_share_session_end(&self) {
        self.inner.clip_share_session_end();
    }

    #[napi]
    pub fn clip_share_peers(&self) -> Vec<SharePeer> {
        self.inner.clip_share_peers()
    }

    /// 在途份数；答不上来为 -1
    #[napi(ts_return_type = "Promise<number>")]
    pub fn clip_share_pending(&self) -> AsyncTask<Job<i32>> {
        let h = self.inner.clone();
        Job::task(move || {
            Ok(h.clip_share_pending()
                .map_or(-1, |n| i32::try_from(n).unwrap_or(i32::MAX)))
        })
    }

    #[napi(ts_return_type = "Promise<ShareResult>")]
    pub fn clip_send_text(&self, key: String, text: String) -> AsyncTask<Job<ShareResult>> {
        let h = self.inner.clone();
        Job::task(move || Ok(h.clip_send_text(&key, text)))
    }

    /// 图片从 `path` 读（在工作线程里读，不占 JS 线程）
    #[napi(ts_return_type = "Promise<ShareResult>")]
    pub fn clip_send_image(&self, key: String, path: String) -> AsyncTask<Job<ShareResult>> {
        let h = self.inner.clone();
        Job::task(move || {
            let bytes = std::fs::read(&path).map_err(|e| rejected(format!("读不了图片：{e}")))?;
            Ok(h.clip_send_image(&key, bytes))
        })
    }

    #[napi(ts_return_type = "Promise<ShareFileResult>")]
    pub fn clip_send_file(
        &self,
        key: String,
        path: String,
        name: String,
    ) -> AsyncTask<Job<ShareFileResult>> {
        let h = self.inner.clone();
        Job::task(move || Ok(h.clip_send_file(&key, &path, &name)))
    }

    #[napi(ts_return_type = "Promise<void>")]
    pub fn transfer_accept(&self, id: String) -> AsyncTask<Job<()>> {
        let h = self.inner.clone();
        Job::task(move || h.transfer_accept(&id).map_err(rejected))
    }

    #[napi(ts_return_type = "Promise<void>")]
    pub fn transfer_reject(&self, id: String) -> AsyncTask<Job<()>> {
        let h = self.inner.clone();
        Job::task(move || h.transfer_reject(&id).map_err(rejected))
    }

    #[napi(ts_return_type = "Promise<void>")]
    pub fn transfer_cancel(&self, id: String) -> AsyncTask<Job<()>> {
        let h = self.inner.clone();
        Job::task(move || h.transfer_cancel(&id).map_err(rejected))
    }

    #[napi]
    pub fn on_local_copy(&self, text: String, excluded: bool) {
        self.inner.on_local_copy(&text, excluded);
    }

    #[napi]
    pub fn on_local_image_copy(&self, png: Uint8Array) {
        self.inner.on_local_image_copy(png.to_vec());
    }

    #[napi(ts_return_type = "Promise<void>")]
    pub fn fetch_image(&self, id: String) -> AsyncTask<Job<()>> {
        let h = self.inner.clone();
        Job::task(move || h.fetch_image(&id).map_err(rejected))
    }

    #[napi]
    pub fn written_by_us(&self, text: String) {
        self.inner.written_by_us(&text);
    }

    #[napi]
    pub fn shutdown(&self) {
        self.inner.shutdown();
    }
}

// ── 电脑形态候选窗（鸿蒙 PC / 二合一） ─────────────────────────────────────────

/// 宿主画字结果：位图左上角在文字盒局部坐标 `(x, y)`，`pixels` 是 `getImageData` 的直通 alpha RGBA。
#[napi(object)]
pub struct HostGlyphs {
    pub x: i32,
    pub y: i32,
    pub w: u32,
    pub h: u32,
    pub pixels: Uint8ClampedArray,
}

/// 候选窗一帧：直通 alpha 的 RGBA（`width × height × 4`），可直接建 PixelMap。
#[napi(object)]
pub struct DesktopCandidateFrame {
    pub width: u32,
    pub height: u32,
    pub rgba: Uint8Array,
    /// 下一次换帧时刻（毫秒，同参数 `t_ms` 的时间轴）；无 = 画面静止
    pub next_ms: Option<f64>,
    pub warnings: Vec<String>,
    /// 命中矩形（设备像素）：tag = 候选页内序号，翻页 100000 / 100001
    pub hits: Vec<DesktopHit>,
}

/// 候选窗一块命中矩形
#[napi(object)]
pub struct DesktopHit {
    pub tag: i32,
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

type MeasureFn = FunctionRef<FnArgs<(String, String)>, Vec<f64>>;
type DrawFn = FunctionRef<FnArgs<(String, String, i32, i32, u32)>, HostGlyphs>;

/// 回调 ArkTS 的画布。只在 `render` / `setTheme` 调用期间、JS 线程上同步使用：调用入口先把当次的
/// `Env` 放进来，回调时借回函数。
struct JsCanvas {
    measure: MeasureFn,
    draw: DrawFn,
    env: Rc<Cell<Option<Env>>>,
}

impl JsCanvas {
    fn env(&self) -> std::result::Result<Env, String> {
        self.env
            .get()
            .ok_or_else(|| "画布回调不在 JS 调用期间".to_string())
    }
}

impl Canvas for JsCanvas {
    fn measure(&self, text: &str, font: &str) -> std::result::Result<(f32, f32), String> {
        let env = self.env()?;
        let f = self.measure.borrow_back(&env).map_err(|e| e.to_string())?;
        let v = f
            .call(FnArgs::from((text.to_string(), font.to_string())))
            .map_err(|e| e.to_string())?;
        match v.as_slice() {
            [w, h] => Ok((*w as f32, *h as f32)),
            _ => Err(format!("measure 应回 [宽, 行高]，实得 {} 项", v.len())),
        }
    }

    fn draw(
        &self,
        text: &str,
        font: &str,
        x0: i32,
        x1: i32,
        ink: u8,
    ) -> std::result::Result<Glyphs, String> {
        let env = self.env()?;
        let f = self.draw.borrow_back(&env).map_err(|e| e.to_string())?;
        let g = f
            .call(FnArgs::from((
                text.to_string(),
                font.to_string(),
                x0,
                x1,
                u32::from(ink),
            )))
            .map_err(|e| e.to_string())?;
        Ok(Glyphs {
            x: g.x,
            y: g.y,
            w: g.w,
            h: g.h,
            rgba: g.pixels.to_vec(),
        })
    }
}

/// 电脑版候选窗渲染器（JS 侧 `DesktopCandidateRenderer`）。逻辑见 [`crate::desktop_candidate`]。
#[napi(js_name = "DesktopCandidateRenderer")]
pub struct JsDesktopCandidateRenderer {
    inner: DesktopCandidateRenderer<JsCanvas>,
    /// 与画布共用：调用期间放当次的 `Env`
    env: Rc<Cell<Option<Env>>>,
}

#[napi]
impl JsDesktopCandidateRenderer {
    /// `measure(text, font) → [宽, 行高]`；`draw(text, font, x0, x1, ink) → HostGlyphs`
    /// （语义同主题编辑器 `js/text.js`，`font` 是 CSS 简写、单位设备像素）。
    #[napi(constructor)]
    pub fn new(measure: MeasureFn, draw: DrawFn) -> Self {
        let env = Rc::new(Cell::new(None));
        Self {
            inner: DesktopCandidateRenderer::new(JsCanvas {
                measure,
                draw,
                env: env.clone(),
            }),
            env,
        }
    }

    /// 换主题（TOML 原文、主题目录名）。返回皮肤告警；解析失败抛错、主题不变。
    #[napi]
    pub fn set_theme(&mut self, env: Env, toml: String, id: String) -> Result<Vec<String>> {
        self.env.set(Some(env));
        let r = self.inner.set_theme(&toml, &id);
        self.env.set(None);
        r.map_err(rejected)
    }

    /// 换成内置主题（电脑版自带的那几套，按目录名）。未知 id 抛错、主题不变。
    #[napi]
    pub fn set_builtin_theme(&mut self, env: Env, id: String) -> Result<Vec<String>> {
        self.env.set(Some(env));
        let r = self.inner.set_builtin_theme(&id);
        self.env.set(None);
        r.map_err(rejected)
    }

    /// 画一帧（参数 JSON，字段同主题编辑器预览的 `RenderOpts`，全可省）。
    #[napi]
    pub fn render(&mut self, env: Env, opts_json: String) -> Result<DesktopCandidateFrame> {
        self.env.set(Some(env));
        let r = self.inner.render(&opts_json);
        self.env.set(None);
        let f = r.map_err(rejected)?;
        Ok(DesktopCandidateFrame {
            width: f.width,
            height: f.height,
            rgba: Uint8Array::new(f.rgba),
            next_ms: f.next_ms,
            warnings: f.warnings,
            hits: f
                .hits
                .iter()
                .map(|h| DesktopHit {
                    tag: h.tag,
                    x: f64::from(h.x),
                    y: f64::from(h.y),
                    w: f64::from(h.w),
                    h: f64::from(h.h),
                })
                .collect(),
        })
    }
}
