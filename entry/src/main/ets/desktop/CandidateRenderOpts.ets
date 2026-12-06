// 电脑形态候选窗的渲染参数：字段名与 Rust 侧 RenderOpts（wind-scene-wasm preview.rs，serde）一致，
// 直接 JSON.stringify 传过去；缺的字段 Rust 侧取默认。
/* eslint-disable @typescript-eslint/naming-convention */

export class CandidateOpt {
  text: string;
  comment: string = '';
  /** 序号标签；空 = 主题槽位，再空按数字 */
  label: string = '';

  constructor(text: string, comment: string = '') {
    this.text = text;
    this.comment = comment;
  }
}

export class CandidateRenderOpts {
  dark: boolean = false;
  vertical: boolean = false;
  /** 编码嵌入（无独立编码栏） */
  embedded: boolean = false;
  /** 在光标上方（上方专属布局） */
  above: boolean = false;
  /** DPI 缩放（屏幕 densityPixels） */
  scale: number = 1;
  candidates: CandidateOpt[] = [];
  /** 候选原样用：空 = 没有候选（实机）；假 = 空时 Rust 侧补示例候选（主题编辑器预览） */
  exact: boolean = true;
  preedit: string = '';
  /** 光标在编码里的字节偏移；缺省 = 末尾 */
  caret: number | undefined = undefined;
  selected: number = 0;
  hover: number = -1;
  page: number = 1;
  total_pages: number = 1;
  mode_label: string = '';
  t_ms: number = 0;
  animate: boolean = false;
  shadow: boolean = true;
  /** 软件阴影（Windows 实机形态）；鸿蒙面板窗口没有系统阴影，画上 */
  soft_shadow: boolean = true;
  font_family: string = '';
  font_weight: number = 0;
  /** 候选字号覆盖（逻辑像素）；0 = 跟随主题 */
  font_size: number = 0;
}
