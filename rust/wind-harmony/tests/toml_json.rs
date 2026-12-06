//! tomlToJson：ArkTS 侧不解析 TOML，统一经这里转 JSON（与核心同一个 toml crate）。
//! 约定见 entry/src/main/ets/common/Toml.ets：日期时间转 RFC 3339 字符串，其余同形。

use wind_harmony::toml_text::toml_to_json;

#[test]
fn tables_arrays_and_scalars_keep_shape() {
    let json = toml_to_json(
        "version = 1\nratio = 0.5\nok = true\nlist = [\"a\", 1]\n[ui.android]\ntheme = \"dark\"\n[[rows]]\nkeys = \"qwe\"\n",
    )
    .unwrap();
    let v: serde_json::Value = serde_json::from_str(&json).unwrap();
    assert_eq!(v["version"], 1);
    assert_eq!(v["ratio"], 0.5);
    assert_eq!(v["ok"], true);
    assert_eq!(v["list"], serde_json::json!(["a", 1]));
    assert_eq!(v["ui"]["android"]["theme"], "dark");
    assert_eq!(v["rows"][0]["keys"], "qwe");
}

#[test]
fn datetimes_become_plain_strings() {
    let json = toml_to_json("d = 2026-12-06\nt = 2026-12-06T05:30:00Z\n").unwrap();
    let v: serde_json::Value = serde_json::from_str(&json).unwrap();
    assert_eq!(v["d"], "2026-12-06");
    assert_eq!(v["t"], "2026-12-06T05:30:00Z");
}

#[test]
fn syntax_error_is_reported_not_panicked() {
    let err = toml_to_json("a = [").unwrap_err();
    assert!(!err.is_empty());
}
