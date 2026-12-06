//! 鸿蒙绑定层的按键流：模拟 ArkTS 侧真实调用序列（`press` 触摸路径为主），
//! 断言 KeyResult 与候选回调。用例取自安卓仓 `wind-android/tests/key_flow.rs`，
//! 只留两端共用、且会被本层投影（摊平的 PressKey / EngineCommand / ConfigValue）影响的部分。
//!
//! 数据取主仓 `build_dev/data`；缺数据时用例**跳过并打印原因**（同安卓仓）。

use std::sync::{Arc, Mutex, MutexGuard};

use wind_harmony::{
    CMD_ENGLISH, CMD_RELOAD_CONFIG, CMD_TOGGLE_PUNCT, CandidateUpdate, ConfigValue, EngineCommand,
    InputStatus, KEY_BACKSPACE, KEY_ENTER, KEY_SPACE, KeyResult, OP_COMMIT, OP_REPLACE_BACKWARD,
    OP_SET_COMPOSITION, PressKey, SOURCE_TOUCH, UiEventListener, WindCore,
};

#[derive(Default)]
struct Recorder {
    /// 每次候选回调的 (preedit, has_candidates)
    candidates: Mutex<Vec<(String, bool)>>,
    hides: Mutex<usize>,
    status: Mutex<Vec<InputStatus>>,
    toasts: Mutex<Vec<String>>,
}

impl UiEventListener for Recorder {
    fn on_candidates(&self, u: CandidateUpdate) {
        self.candidates
            .lock()
            .unwrap()
            .push((u.preedit, u.has_candidates));
    }
    fn on_hide_candidates(&self) {
        *self.hides.lock().unwrap() += 1;
    }
    fn on_status(&self, status: InputStatus) {
        self.status.lock().unwrap().push(status);
    }
    fn on_toast(&self, text: String) {
        self.toasts.lock().unwrap().push(text);
    }
}

fn data_dir() -> std::path::PathBuf {
    std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../WindInput/build_dev/data")
}

/// 用户目录注入是进程级的（`Config::set_dir_override`），并行构造会互相盖掉，
/// 所有用例整段持锁串行跑（安卓仓踩过：写配置的测试会写到隔壁测试的目录里）。
static ENV_LOCK: Mutex<()> = Mutex::new(());

struct Fixture {
    core: WindCore,
    rec: Arc<Recorder>,
    _guard: MutexGuard<'static, ()>,
}

/// `tag` 每个用例各不相同：redb 是进程级独占锁，共用 userdata.redb 会让 store 静默退化。
fn setup(tag: &str) -> Option<Fixture> {
    if !data_dir().join("schemas/wubi86.schema.toml").exists() {
        eprintln!(
            "跳过：缺少主仓 build_dev/data 方案（{}）",
            data_dir().display()
        );
        return None;
    }
    let guard = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let rec = Arc::new(Recorder::default());
    let user_root = std::env::temp_dir().join(format!("wind-harmony-test-{tag}"));
    let _ = std::fs::remove_dir_all(&user_root);
    let core = WindCore::new(
        &data_dir().to_string_lossy(),
        &user_root.to_string_lossy(),
        &user_root.join("local").to_string_lossy(),
        "wubi86",
        rec.clone(),
    );
    core.focus_gained();
    Some(Fixture {
        core,
        rec,
        _guard: guard,
    })
}

/// 等泵线程把回调送达（跨线程通道）
fn settle() {
    std::thread::sleep(std::time::Duration::from_millis(120));
}

fn typ(core: &WindCore, s: &str) -> KeyResult {
    let mut last = KeyResult::default();
    for c in s.chars() {
        last = core.press(&PressKey::char(&c.to_string(), false), SOURCE_TOUCH);
    }
    last
}

fn committed(r: &KeyResult) -> String {
    r.ops
        .iter()
        .filter(|o| o.kind == OP_COMMIT)
        .map(|o| o.text.as_str())
        .collect()
}

fn has_text(r: &KeyResult) -> bool {
    r.ops
        .iter()
        .any(|o| (o.kind == OP_COMMIT || o.kind == OP_REPLACE_BACKWARD) && !o.text.is_empty())
}

fn is_hanzi(c: char) -> bool {
    ('\u{4e00}'..='\u{9fff}').contains(&c)
}

fn select_schema(core: &WindCore, id: &str) -> bool {
    let Some(idx) = core.schemas().iter().position(|s| s.id == id) else {
        return false;
    };
    assert!(core.run_command(&EngineCommand::select_schema(idx as u32)));
    settle();
    true
}

/// 五笔：触摸打编码出组合区指令与候选，空格上屏汉字。
#[test]
fn wubi_touch_compose_and_space_commit() {
    let Some(f) = setup("wubi_touch") else { return };
    let r = typ(&f.core, "gg");
    assert!(r.consumed, "中文模式字母应被吃");
    assert!(
        r.ops.iter().any(|o| o.kind == OP_SET_COMPOSITION),
        "应产出 SetComposition，实得 {:?}",
        r.ops
    );
    settle();
    let last = f.rec.candidates.lock().unwrap().last().cloned();
    assert_eq!(
        last,
        Some(("gg".to_string(), true)),
        "候选帧应带编码且有候选"
    );
    assert!(!f.core.candidates(0, 10).items.is_empty());

    let r = f.core.press(&PressKey::of(KEY_SPACE), SOURCE_TOUCH);
    let text = committed(&r);
    assert!(text.chars().any(is_hanzi), "空格应上屏汉字，实得 {text:?}");
}

/// 两轮输入候选都要下发（安卓真机踩过：第二轮不出候选）。
#[test]
fn candidates_appear_on_every_round() {
    let Some(f) = setup("every_round") else {
        return;
    };
    typ(&f.core, "aa");
    f.core.press(&PressKey::of(KEY_SPACE), SOURCE_TOUCH);
    settle();
    f.rec.candidates.lock().unwrap().clear();
    typ(&f.core, "aa");
    settle();
    let any = f.rec.candidates.lock().unwrap().iter().any(|(_, has)| *has);
    assert!(any, "第二轮必须同样下发候选");
}

/// 空缓冲下的功能键不能既消费又无输出（否则 ArkTS 侧回车 / 退格失效）。
#[test]
fn empty_buffer_function_keys_not_swallowed() {
    let Some(f) = setup("empty_keys") else { return };
    for kind in [KEY_SPACE, KEY_ENTER, KEY_BACKSPACE] {
        let r = f.core.press(&PressKey::of(kind), SOURCE_TOUCH);
        assert!(
            !r.consumed || has_text(&r),
            "空缓冲 kind={kind}：不能既消费又无输出，实得 {r:?}"
        );
    }
}

/// 退格把编码删空后，组合区清空、候选隐藏。
#[test]
fn backspace_clears_composition() {
    let Some(f) = setup("backspace") else { return };
    typ(&f.core, "a");
    settle();
    let r = f.core.press(&PressKey::of(KEY_BACKSPACE), SOURCE_TOUCH);
    assert!(r.consumed, "有编码时退格应被吃");
    assert!(
        r.ops
            .iter()
            .any(|o| o.kind == OP_SET_COMPOSITION && o.text.is_empty()),
        "删空编码应下发空组合区，实得 {:?}",
        r.ops
    );
    assert_eq!(f.core.candidates(0, 5).total, 0, "删空后不应再有候选");
}

/// 按绝对下标选第 13 个候选：上屏它本身（候选栏横滑的前提）。
#[test]
fn select_candidate_beyond_first_page() {
    let Some(f) = setup("select_beyond") else {
        return;
    };
    typ(&f.core, "a");
    settle();
    let w = f.core.candidates(0, 40);
    assert!(
        w.items.len() > 12,
        "需要至少 13 个候选，实得 {}",
        w.items.len()
    );
    let target = w.items[12].clone();
    let r = f.core.select_candidate(12);
    assert_eq!(committed(&r), target);
}

/// 全拼：nihao + 空格上屏汉字（守方案数据随包这件事本身）。
#[test]
fn pinyin_schema_produces_hanzi() {
    let Some(f) = setup("pinyin") else { return };
    if !select_schema(&f.core, "pinyin") {
        eprintln!("跳过：未安装全拼方案");
        return;
    }
    typ(&f.core, "nihao");
    let r = f.core.press(&PressKey::of(KEY_SPACE), SOURCE_TOUCH);
    let text = committed(&r);
    assert!(
        text.chars().any(is_hanzi),
        "nihao 空格应上屏汉字，实得 {text:?}"
    );
}

/// 摊平命令：中英标点、切英文都要经推送回报状态。
#[test]
fn engine_command_toggles_status() {
    let Some(f) = setup("commands") else { return };
    f.rec.status.lock().unwrap().clear();
    assert!(f.core.run_command(&EngineCommand::of(CMD_TOGGLE_PUNCT)));
    settle();
    let punct = f.rec.status.lock().unwrap().last().map(|s| s.chinese_punct);
    assert_eq!(punct, Some(false), "中文标点应被关掉并推送新状态");

    assert!(f.core.run_command(&EngineCommand::of(CMD_ENGLISH)));
    settle();
    let chinese = f.rec.status.lock().unwrap().last().map(|s| s.chinese_mode);
    assert_eq!(chinese, Some(false), "切英文应推送 chinese_mode=false");

    // 英文模式字母要么交还宿主（宿主自己 insertText），要么核心自己上屏，不能被吞
    let r = typ(&f.core, "a");
    assert!(
        (!r.consumed && r.ops.is_empty()) || committed(&r) == "a",
        "英文模式字母应直出，实得 {r:?}"
    );
}

/// 摊平投影的边界：未知命令、多字符按键都不能被当成有效输入。
#[test]
fn malformed_flattened_inputs_are_rejected() {
    let Some(f) = setup("malformed") else { return };
    assert!(
        !f.core.run_command(&EngineCommand::of(99)),
        "未知命令应返回 false"
    );
    let r = f.core.press(&PressKey::char("ab", false), SOURCE_TOUCH);
    assert!(
        !r.consumed && r.ops.is_empty(),
        "多字符按键应不接，实得 {r:?}"
    );
    let r = f.core.press(&PressKey::of(42), SOURCE_TOUCH);
    assert!(!r.consumed && r.ops.is_empty(), "未知按键类型应不接");
}

/// 在 8MB 栈的线程里跑：`ReloadConfig` 同步重建引擎，调用栈深，测试线程默认 2MB 会爆栈
/// （安卓仓同样处理）。ArkTS 侧调用它的线程栈大小要另行核实，见 docs/architecture.md。
fn on_big_stack(body: impl FnOnce() + Send) {
    std::thread::scope(|s| {
        std::thread::Builder::new()
            .stack_size(8 << 20)
            .spawn_scoped(s, body)
            .expect("起测试线程")
            .join()
            .expect("用例体应通过");
    });
}

/// 配置写入：摊平的 ConfigValue 落到用户层，重载后快照里看得到；缺字段报错而不是写默认值。
#[test]
fn config_set_roundtrip() {
    let Some(f) = setup("config") else { return };
    on_big_stack(|| config_set_roundtrip_body(&f.core));
}

fn config_set_roundtrip_body(f: &WindCore) {
    let registry = f.config_registry();
    let Some(field) = registry.iter().find(|x| x.ty == "bool") else {
        panic!("注册表里没有 bool 字段");
    };
    let key = field.key.clone();
    let before = f.config_snapshot();

    let missing = ConfigValue {
        kind: 0,
        ..ConfigValue::default()
    };
    assert!(f.config_set(&key, &missing).is_err(), "缺 b 字段应报错");

    // 取当前值的反面写回，快照必须变化
    let current_true = toml::from_str::<toml::Value>(&before)
        .ok()
        .and_then(|v| {
            key.split('.')
                .try_fold(&v, |acc, k| acc.get(k))
                .and_then(|x| x.as_bool())
        })
        .unwrap_or(false);
    let value = ConfigValue {
        kind: 0,
        b: Some(!current_true),
        ..ConfigValue::default()
    };
    f.config_set(&key, &value).expect("写配置");
    assert!(f.run_command(&EngineCommand::of(CMD_RELOAD_CONFIG)));
    settle();
    assert_ne!(f.config_snapshot(), before, "写 {key} 后快照应变化");
}

/// 已装方案与可选方案列表都有内容，且恰有一个活跃方案。
#[test]
fn schema_lists_are_consistent() {
    let Some(f) = setup("schemas") else { return };
    let list = f.core.schemas();
    assert_eq!(list.iter().filter(|s| s.active).count(), 1, "{list:?}");
    let installed = f.core.installed_schemas();
    assert!(installed.iter().any(|s| s.id == "wubi86" && s.enabled));
    assert!(installed.iter().any(|s| s.locked), "英文方案应锁定为不可关");
}
