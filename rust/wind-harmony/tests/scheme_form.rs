//! 方案设置表单在**鸿蒙随包数据**（rawfile/data）上的读写：读全拼表单、改一项、重载后读回新值、恢复后回到方案默认。

use std::sync::{Arc, Mutex};

use wind_harmony::{
    CandidateUpdate, ConfigValue, InputStatus, SchemeFormSet, UiEventListener, WindCore,
};

struct Silent;
impl UiEventListener for Silent {
    fn on_candidates(&self, _u: CandidateUpdate) {}
    fn on_hide_candidates(&self) {}
    fn on_status(&self, _s: InputStatus) {}
    fn on_notice(&self, _kind: wind_harmony::NoticeKind, _t: String) {}
}

static LOCK: Mutex<()> = Mutex::new(());

fn assets() -> std::path::PathBuf {
    std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../entry/src/main/resources/rawfile/data")
}

fn value(text: &str, key: &str) -> Option<String> {
    let t: toml::Table = toml::from_str(text).unwrap();
    t.get(key).map(|v| v.to_string())
}

/// 写口末尾会同步重载配置，调用栈深，测试线程默认 2MB 不保险，放到 8MB 栈的线程里跑。
#[test]
fn scheme_form_roundtrip_on_bundled_data() {
    let _g = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    std::thread::scope(|s| {
        std::thread::Builder::new()
            .stack_size(8 << 20)
            .spawn_scoped(s, roundtrip_body)
            .expect("起测试线程")
            .join()
            .expect("方案表单往返应通过");
    });
}

fn roundtrip_body() {
    let root = std::env::temp_dir().join("wind-harmony-test-scheme-form");
    let _ = std::fs::remove_dir_all(&root);

    let core = WindCore::new(
        &assets().to_string_lossy(),
        &root.join("u").to_string_lossy(),
        &root.join("l").to_string_lossy(),
        "pinyin",
        Arc::new(Silent),
    );
    let key = "schema.pinyin.sentence_count";
    let f = core.scheme_form("pinyin").unwrap();
    let default = value(&f.default_values, key).expect("全拼表单应有智能组词条数");
    assert_eq!(value(&f.effective, key).as_deref(), Some(default.as_str()));

    core.apply_scheme_form(
        "pinyin",
        &[SchemeFormSet {
            key: key.to_string(),
            value: ConfigValue {
                kind: 1,
                i: Some(5),
                ..ConfigValue::default()
            },
        }],
        &[],
    )
    .unwrap();
    let f = core.scheme_form("pinyin").unwrap();
    assert_eq!(value(&f.effective, key).as_deref(), Some("5"));
    let sp = core.scheme_form("shuangpin").unwrap();
    assert_eq!(
        value(&sp.effective, key).as_deref(),
        Some(default.as_str()),
        "双拼不受影响"
    );

    core.apply_scheme_form("pinyin", &[], &[key.to_string()])
        .unwrap();
    let f = core.scheme_form("pinyin").unwrap();
    assert_eq!(value(&f.effective, key).as_deref(), Some(default.as_str()));
}
