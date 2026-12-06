//! TOML → JSON 文本，供 ArkTS 侧读取布局、键位、皮肤、设置清单、keyboard.toml 等。
//!
//! ArkTS 没有可靠的 TOML 解析库，自己写一个又会与核心的解析行为漂移（转义、多行串、点分键……）。
//! 用核心同一版本的 `toml` crate 解析，再按 JSON 交出去：ArkTS `JSON.parse` 后得到
//! `TomlTable`（entry/src/main/ets/common/Toml.ets）。日期时间在 JSON 里没有对应类型，转成
//! RFC 3339 字符串（与 host 测试里 smol-toml 造的对象同形）。

use serde_json::{Map, Number, Value as Json};
use toml::Value as Toml;

/// 解析失败返回错误文案（行列号由 toml crate 给出），从不 panic。
pub fn toml_to_json(text: &str) -> Result<String, String> {
    let value: Toml = text.parse::<Toml>().map_err(|e| e.to_string())?;
    Ok(convert(value).to_string())
}

fn convert(v: Toml) -> Json {
    match v {
        Toml::String(s) => Json::String(s),
        Toml::Integer(i) => Json::Number(i.into()),
        // NaN / 无穷在 JSON 里不可表示：退成 null，读取方按「类型不符」回退默认值
        Toml::Float(f) => Number::from_f64(f).map_or(Json::Null, Json::Number),
        Toml::Boolean(b) => Json::Bool(b),
        Toml::Datetime(d) => Json::String(d.to_string()),
        Toml::Array(a) => Json::Array(a.into_iter().map(convert).collect()),
        Toml::Table(t) => Json::Object(
            t.into_iter()
                .map(|(k, v)| (k, convert(v)))
                .collect::<Map<_, _>>(),
        ),
    }
}
