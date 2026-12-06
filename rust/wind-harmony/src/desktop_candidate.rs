//! 电脑形态（鸿蒙 PC / 二合一）的候选窗渲染：电脑版同一条 `wind-scene` 管线（经主题编辑器的
//! [`Preview`]），主题文本 + 候选 → 一帧直通 alpha 的 RGBA。
//!
//! 文字量宽与画字由宿主实现 [`Canvas`]（ArkTS `OffscreenCanvas`，见 napi 包装），本模块只做参数
//! 转换，host 上用假画布单测。

use wind_mobile::candidate_window::builtin;
use wind_mobile::candidate_window::canvas::Canvas;
use wind_mobile::candidate_window::preview::{Frame, Preview, RenderOpts};

pub use wind_mobile::candidate_window::canvas::Glyphs;

/// 候选窗渲染器：持有主题、皮肤与跨帧状态（装饰动画、告警去重）。
pub struct DesktopCandidateRenderer<C: Canvas> {
    preview: Preview<C>,
}

impl<C: Canvas> DesktopCandidateRenderer<C> {
    /// 起手是内置 `default` 主题。
    pub fn new(canvas: C) -> Self {
        Self {
            preview: Preview::new(canvas),
        }
    }

    /// 换主题（主题 TOML 原文；`id` 为主题目录名）。返回解析期间的皮肤告警；失败时主题不变。
    pub fn set_theme(&mut self, toml: &str, id: &str) -> Result<Vec<String>, String> {
        self.preview.set_theme(toml, id, Vec::new())
    }

    /// 换成内置主题（电脑版 `data/themes/` 编进产物的那几套，按目录名，如 `default` / `msime`）。
    pub fn set_builtin_theme(&mut self, id: &str) -> Result<Vec<String>, String> {
        let text = builtin::theme_text(id).ok_or_else(|| format!("没有内置主题「{id}」"))?;
        self.set_theme(&text, id)
    }

    /// 按参数（JSON，字段同 [`RenderOpts`]，全可省）画一帧。
    pub fn render(&mut self, opts_json: &str) -> Result<Frame, String> {
        let opts: RenderOpts =
            serde_json::from_str(opts_json).map_err(|e| format!("候选窗参数无效：{e}"))?;
        self.preview.render(&opts)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 每字 10 px 宽、行高 20；画字回一块全白位图。
    struct FakeCanvas;

    impl Canvas for FakeCanvas {
        fn measure(&self, text: &str, _font: &str) -> Result<(f32, f32), String> {
            Ok((text.chars().count() as f32 * 10.0, 20.0))
        }

        fn draw(
            &self,
            text: &str,
            _font: &str,
            x0: i32,
            x1: i32,
            _ink: u8,
        ) -> Result<Glyphs, String> {
            let w = (text.chars().count() as i32 * 10).min(x1).max(x0) - x0;
            let w = w.max(0) as u32;
            Ok(Glyphs {
                x: x0,
                y: 0,
                w,
                h: 20,
                rgba: vec![255; (w * 20 * 4) as usize],
            })
        }
    }

    #[test]
    fn renders_a_frame_with_given_candidates() {
        let mut r = DesktopCandidateRenderer::new(FakeCanvas);
        let f = r
            .render(r#"{"preedit":"nihao","candidates":[{"text":"你好"},{"text":"拟好"}],"page":1,"total_pages":1}"#)
            .unwrap();
        assert!(f.width > 0 && f.height > 0);
        assert_eq!(f.rgba.len(), (f.width * f.height * 4) as usize);
    }

    #[test]
    fn bad_options_are_reported_not_panicked() {
        let mut r = DesktopCandidateRenderer::new(FakeCanvas);
        let Err(e) = r.render("{") else {
            panic!("坏参数应报错")
        };
        assert!(e.contains("候选窗参数无效"), "{e}");
    }

    #[test]
    fn builtin_themes_load_by_id() {
        let mut r = DesktopCandidateRenderer::new(FakeCanvas);
        assert!(r.set_builtin_theme("msime").is_ok());
        assert!(r.render("{}").is_ok());
        let Err(e) = r.set_builtin_theme("没有这个") else {
            panic!("未知主题应报错")
        };
        assert!(e.contains("没有内置主题"), "{e}");
    }

    #[test]
    fn broken_theme_keeps_the_current_one() {
        let mut r = DesktopCandidateRenderer::new(FakeCanvas);
        assert!(r.set_theme("这不是 toml = [", "x").is_err());
        assert!(r.render("{}").is_ok());
    }
}
