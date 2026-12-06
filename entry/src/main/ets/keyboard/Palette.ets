// 键盘域调色板模型（移植自安卓 keyboard/Palette.kt 的数据部分）。
//
// 所有自绘视图与面板的颜色只从这里取；数据来自 SkinRuntime（皮肤的不可变运行时形态）。
// 槽位按**语义**命名而不是按颜色——accentSoft 在深色里并不「浅」。
//
// 颜色编码：0xAARRGGBB 的**无符号** number（安卓是同样 32 位的有符号 Int，位模式一致；
// ArkUI 的 Color 数值入参也是 0xAARRGGBB）。
//
// 平台部分不在此：Android 的 Context / Configuration 读系统深浅色，改为由调用方把
// 「系统是否深色」当入参传给 PaletteResolve.ets 的 resolvePalette。
//
// 安卓是 data class（有默认值的回退槽位）：这里用「全量构造 + 静态工厂 withDefaults」——
// withDefaults 只给前 15 个基础槽位，其余按回退链取值，与 Kotlin 默认参数等价。

export class Palette {
  /** 键盘底色（键与键之间的缝） */
  background: number;
  /** 列表行 / 面板内容区的面 */
  surface: number;
  /** 普通键面 */
  key: number;
  /** 功能键面（Shift / 退格 / 切换等） */
  keySpecial: number;
  /** 按下高亮 */
  keyPressed: number;
  /** 主文字 */
  text: number;
  /** 次要文字：副字符提示、页码、空态说明 */
  hint: number;
  /** 强调色 */
  accent: number;
  /** 强调色上的文字 */
  onAccent: number;
  /** 强调色的淡底 */
  accentSoft: number;
  /** 强调色的文字形态 */
  accentText: number;
  /** 编码栏里的编码文字 */
  preedit: number;
  /** 候选分隔线 */
  separator: number;
  /** 工具栏图标 */
  icon: number;
  /** 气泡描边 */
  border: number;
  // ── 阶段 1 新增槽位：缺省按回退链取现有槽位 ──
  /** 普通键的主字（缺省 text） */
  keyText: number;
  /** 功能键的字与图标（缺省 text） */
  keySpecialText: number;
  /** 键面角标（缺省 hint） */
  keyHint: number;
  /** 强调键面（缺省 accent） */
  keyAccent: number;
  /** 键面描边（0 = 不描边） */
  keyBorder: number;
  /** 键面下沿投影色（0 = 不画） */
  keyShadow: number;
  /** 条区底色（缺省 background） */
  barBackground: number;
  /** 候选字（缺省 text） */
  candidateText: number;
  /** 选中候选的文字（缺省 accentText） */
  candidateSelected: number;
  /** 候选注释（缺省 hint） */
  candidateComment: number;
  /** 长按气泡 / 候选菜单底（缺省 key） */
  popupBackground: number;
  /** 气泡描边（缺省 border） */
  popupBorder: number;
  /** 气泡文字（缺省 text） */
  popupText: number;
  /** 气泡选中项底（缺省 accentSoft） */
  popupSelected: number;
  /** 面板内容区（缺省 surface） */
  panelBackground: number;
  /** 背景图上的遮罩色（0 = 无） */
  scrim: number;

  constructor(
    background: number, surface: number, key: number, keySpecial: number, keyPressed: number,
    text: number, hint: number, accent: number, onAccent: number, accentSoft: number,
    accentText: number, preedit: number, separator: number, icon: number, border: number,
    keyText: number, keySpecialText: number, keyHint: number, keyAccent: number,
    keyBorder: number, keyShadow: number, barBackground: number, candidateText: number,
    candidateSelected: number, candidateComment: number, popupBackground: number,
    popupBorder: number, popupText: number, popupSelected: number, panelBackground: number,
    scrim: number) {
    this.background = background;
    this.surface = surface;
    this.key = key;
    this.keySpecial = keySpecial;
    this.keyPressed = keyPressed;
    this.text = text;
    this.hint = hint;
    this.accent = accent;
    this.onAccent = onAccent;
    this.accentSoft = accentSoft;
    this.accentText = accentText;
    this.preedit = preedit;
    this.separator = separator;
    this.icon = icon;
    this.border = border;
    this.keyText = keyText;
    this.keySpecialText = keySpecialText;
    this.keyHint = keyHint;
    this.keyAccent = keyAccent;
    this.keyBorder = keyBorder;
    this.keyShadow = keyShadow;
    this.barBackground = barBackground;
    this.candidateText = candidateText;
    this.candidateSelected = candidateSelected;
    this.candidateComment = candidateComment;
    this.popupBackground = popupBackground;
    this.popupBorder = popupBorder;
    this.popupText = popupText;
    this.popupSelected = popupSelected;
    this.panelBackground = panelBackground;
    this.scrim = scrim;
  }

  /** 只给 15 个基础槽位，其余取 Kotlin 默认参数同款的回退值 */
  static withDefaults(
    background: number, surface: number, key: number, keySpecial: number, keyPressed: number,
    text: number, hint: number, accent: number, onAccent: number, accentSoft: number,
    accentText: number, preedit: number, separator: number, icon: number, border: number): Palette {
    return new Palette(
      background, surface, key, keySpecial, keyPressed, text, hint, accent, onAccent, accentSoft,
      accentText, preedit, separator, icon, border,
      text, text, hint, accent, 0, 0, background, text, accentText, hint, key, border, text,
      accentSoft, surface, 0);
  }

  /** 逐槽位相等（data class 的 equals）：解析器靠它判断「与默认逐项相同就复用默认实例」 */
  equals(o: Palette): boolean {
    return this.background === o.background && this.surface === o.surface && this.key === o.key &&
      this.keySpecial === o.keySpecial && this.keyPressed === o.keyPressed && this.text === o.text &&
      this.hint === o.hint && this.accent === o.accent && this.onAccent === o.onAccent &&
      this.accentSoft === o.accentSoft && this.accentText === o.accentText &&
      this.preedit === o.preedit && this.separator === o.separator && this.icon === o.icon &&
      this.border === o.border && this.keyText === o.keyText &&
      this.keySpecialText === o.keySpecialText && this.keyHint === o.keyHint &&
      this.keyAccent === o.keyAccent && this.keyBorder === o.keyBorder &&
      this.keyShadow === o.keyShadow && this.barBackground === o.barBackground &&
      this.candidateText === o.candidateText && this.candidateSelected === o.candidateSelected &&
      this.candidateComment === o.candidateComment && this.popupBackground === o.popupBackground &&
      this.popupBorder === o.popupBorder && this.popupText === o.popupText &&
      this.popupSelected === o.popupSelected && this.panelBackground === o.panelBackground &&
      this.scrim === o.scrim;
  }
}
