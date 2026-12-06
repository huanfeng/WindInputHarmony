// 键位模型与内置布局（移植自安卓 keyboard/KeyboardLayout.kt）。
//
// 内置布局是 TOML 布局解析失败时的兜底，也是出厂布局的权威对照（LayoutParserTest 逐项比对两者）。
// 平台差异：
// - 安卓 Kotlin 的 Float 是 32 位，宽度权重在 KeyDef 构造时按 Math.fround 取整，累加后的比较与安卓一致；
// - 字符（Kotlin Char）用长度为 1 的字符串表示（UTF-16 单元，与 Kotlin 一致）；
// - `KeyboardLayouts.qwerty` 等做成惰性静态访问器：LayoutIds 与本文件互相引用，惰性求值避开模块初始化环；
// - KeyboardDimens 里依赖皮肤的 geometry 用本文件里的最小 SkinGeometry 顶上，皮肤区落地后再换成它的类型。
// 视图层（绘制、触摸）不在这里。

import { KeyOutput } from './keymap/Keymap';
import { LayoutIds } from './LayoutIds';

export enum KeyActionKind {
  /** 字符键：小写形态，Shift 态由视图层换算 */
  TEXT = 'Text',
  BACKSPACE = 'Backspace',
  ENTER = 'Enter',
  SPACE = 'Space',
  SHIFT = 'Shift',
  SWITCH_SYMBOLS = 'SwitchSymbols',
  /**
   * 中英切换（底栏，回车左侧）。点击 = 在中文方案与**英文方案**之间切换（不是系统英文模式：
   * 后者只把字母直通宿主、没有候选）。长按 = 打开快捷面板。
   */
  SWITCH_LANG = 'SwitchLang',
  /** 打开表情面板（123 层底栏） */
  EMOJI = 'Emoji',
  /**
   * 原样上屏，**不经引擎**。用于九宫格数字键盘和 123 层的半角句点：那里要的就是键面上那个字符，
   * 中文模式下也不能被引擎转成「。」，有编码时数字也不能变成选词。
   */
  COMMIT = 'Commit',
  /** 打开分类符号页（123 层、数字键盘的「符号」键） */
  SYMBOL_PAGE = 'SymbolPage',
  /** 切到九宫格数字键盘（123 层的「1234」键） */
  NUMBER_PAD = 'NumberPad',
  /**
   * 九宫格拼音的编码键：value 是上报给核心的键字符（`2`-`9`，分词键是 `'`），进编码缓冲，不是数字。
   * 上滑出的真数字走 COMMIT。
   */
  KEYPAD = 'Keypad',
  /** 重输：清掉正在组的编码（九宫格右列） */
  CLEAR_INPUT = 'ClearInput',
  /** 占位空白：不绘制、不响应。落在空白里的触点归最近的键，边缘不会点空。 */
  SPACER = 'Spacer',
}

/**
 * 键动作。安卓是 sealed interface（Text / Commit / Keypad 带参数，其余 data object），
 * 这里合成一个带 kind 的 class：value 在 TEXT / KEYPAD 里是字符，在 COMMIT 里是文本，其余为空串。
 */
export class KeyAction {
  readonly kind: KeyActionKind;
  readonly value: string;

  constructor(kind: KeyActionKind, value: string) {
    this.kind = kind;
    this.value = value;
  }

  static readonly BACKSPACE: KeyAction = new KeyAction(KeyActionKind.BACKSPACE, '');
  static readonly ENTER: KeyAction = new KeyAction(KeyActionKind.ENTER, '');
  static readonly SPACE: KeyAction = new KeyAction(KeyActionKind.SPACE, '');
  static readonly SHIFT: KeyAction = new KeyAction(KeyActionKind.SHIFT, '');
  static readonly SWITCH_SYMBOLS: KeyAction = new KeyAction(KeyActionKind.SWITCH_SYMBOLS, '');
  static readonly SWITCH_LANG: KeyAction = new KeyAction(KeyActionKind.SWITCH_LANG, '');
  static readonly EMOJI: KeyAction = new KeyAction(KeyActionKind.EMOJI, '');
  static readonly SYMBOL_PAGE: KeyAction = new KeyAction(KeyActionKind.SYMBOL_PAGE, '');
  static readonly NUMBER_PAD: KeyAction = new KeyAction(KeyActionKind.NUMBER_PAD, '');
  static readonly CLEAR_INPUT: KeyAction = new KeyAction(KeyActionKind.CLEAR_INPUT, '');
  static readonly SPACER: KeyAction = new KeyAction(KeyActionKind.SPACER, '');

  static text(c: string): KeyAction {
    return new KeyAction(KeyActionKind.TEXT, c);
  }

  static commit(text: string): KeyAction {
    return new KeyAction(KeyActionKind.COMMIT, text);
  }

  static keypad(key: string): KeyAction {
    return new KeyAction(KeyActionKind.KEYPAD, key);
  }

  equals(o: KeyAction): boolean {
    return this.kind === o.kind && this.value === o.value;
  }

  /** 是不是（任意字符的）字符键 */
  isText(): boolean {
    return this.kind === KeyActionKind.TEXT;
  }

  /** 是不是字符为 c 的字符键（对应 Kotlin `(action as? Text)?.char == c`） */
  isTextChar(c: string): boolean {
    return this.kind === KeyActionKind.TEXT && this.value === c;
  }
}

/** Kotlin `Char.isLetter()` 的近似：ASCII 字母，或有大小写之分的非 ASCII 字母，或 CJK 等 Unicode 字母 */
export function isLetterChar(c: string): boolean {
  if (c.length === 0) {
    return false;
  }
  const code = c.charCodeAt(0);
  if ((code >= 0x41 && code <= 0x5a) || (code >= 0x61 && code <= 0x7a)) {
    return true;
  }
  if (code < 0x80) {
    return false;
  }
  return /\p{L}/u.test(c);
}

/** 键定义。安卓是不可变 data class + copy；这里字段可写，用 copy() 复制后再改，withXxx 链式设置 */
export class KeyDef {
  label: string;
  action: KeyAction;
  /** 相对宽度权重，同一行内按权重分配 */
  widthWeight: number;
  /** 特殊键（功能键）用不同底色 */
  isSpecial: boolean = false;
  /** 上滑输出的副字符（右上角小字提示） */
  swipeUp: string | null = null;
  /** 长按气泡字符集（每字符一项，横移选择）；空 = 无气泡 */
  longPress: string = '';
  /** longPress 气泡初始高亮第几项（长按不动抬手即出它）；字母键另有规则，见 popupInitialIndex */
  longPressInitial: number = 0;
  /** 英文模式下改输出的字符（`，。`合一键：中文点按是逗号，英文是句点）；null = 同 action */
  enText: string | null = null;
  /** 英文模式下的上滑字符；null = 同 swipeUp */
  enSwipeUp: string | null = null;
  /** 纵向占几行（数字键盘的「换行」占两行）；下面那一行同一位置要放等宽的占位空白 */
  rowSpan: number = 1;
  /** 强调色键面（123 层、数字键盘左下角的返回键） */
  isAccent: boolean = false;
  /**
   * 稳定 id（用户键位覆盖的锚点），规则见 LayoutIds。构造处不必写：解析布局 / 内置布局出口统一补齐；
   * 空串 = 尚未分配。只是标识，不参与任何绘制与手势逻辑。
   */
  id: string = '';
  /**
   * 用户键位覆盖带来的上滑输出（keymap.toml）：多字符文本或功能动作。单字符覆盖直接落在 swipeUp，
   * 所以出厂布局里它恒为 null。非 null 时 swipeUp / enSwipeUp 已被清空。
   */
  upOut: KeyOutput | null = null;
  /** 用户键位覆盖带来的下滑输出；出厂布局没有下滑，恒为 null = 无下滑手势 */
  downOut: KeyOutput | null = null;

  constructor(label: string, action: KeyAction, widthWeight: number = 1) {
    this.label = label;
    this.action = action;
    this.widthWeight = Math.fround(widthWeight);
  }

  copy(): KeyDef {
    const k = new KeyDef(this.label, this.action, this.widthWeight);
    k.isSpecial = this.isSpecial;
    k.swipeUp = this.swipeUp;
    k.longPress = this.longPress;
    k.longPressInitial = this.longPressInitial;
    k.enText = this.enText;
    k.enSwipeUp = this.enSwipeUp;
    k.rowSpan = this.rowSpan;
    k.isAccent = this.isAccent;
    k.id = this.id;
    k.upOut = this.upOut;
    k.downOut = this.downOut;
    return k;
  }

  withWidth(w: number): KeyDef {
    this.widthWeight = Math.fround(w);
    return this;
  }

  withSpecial(b: boolean = true): KeyDef {
    this.isSpecial = b;
    return this;
  }

  withAccent(b: boolean = true): KeyDef {
    this.isAccent = b;
    return this;
  }

  withSwipeUp(c: string | null): KeyDef {
    this.swipeUp = c;
    return this;
  }

  withEnSwipeUp(c: string | null): KeyDef {
    this.enSwipeUp = c;
    return this;
  }

  withEnText(c: string | null): KeyDef {
    this.enText = c;
    return this;
  }

  withLongPress(s: string, initial: number = 0): KeyDef {
    this.longPress = s;
    this.longPressInitial = initial;
    return this;
  }

  withRowSpan(n: number): KeyDef {
    this.rowSpan = n;
    return this;
  }

  withId(id: string): KeyDef {
    this.id = id;
    return this;
  }

  withLabel(label: string): KeyDef {
    this.label = label;
    return this;
  }

  withAction(action: KeyAction): KeyDef {
    this.action = action;
    return this;
  }

  withUpOut(o: KeyOutput | null): KeyDef {
    this.upOut = o;
    return this;
  }

  withDownOut(o: KeyOutput | null): KeyDef {
    this.downOut = o;
    return this;
  }

  /** 按当前模式取点按输出的字符；非字符键为 null */
  textFor(english: boolean): string | null {
    if (english && this.enText !== null) {
      return this.enText;
    }
    return this.action.kind === KeyActionKind.TEXT ? this.action.value : null;
  }

  /** 按当前模式取上滑字符 */
  swipeFor(english: boolean): string | null {
    return english && this.enSwipeUp !== null ? this.enSwipeUp : this.swipeUp;
  }

  /** 小写字母键（含首行）：长按气泡是 [大写 | 符号 | 小写]，符号取当前模式的上滑字符 */
  private isLetterPopupKey(): boolean {
    if (this.longPress.length !== 0 || this.action.kind !== KeyActionKind.TEXT) {
      return false;
    }
    const c = this.action.value;
    return c.length === 1 && c >= 'a' && c <= 'z';
  }

  /**
   * 长按气泡字符集（每字符一项）。字母键是「大写、符号、小写」，没有上滑字符时退回「小写、大写」的旧样式；
   * 其余键用布局里的 longPress。
   */
  popupChars(english: boolean): string {
    if (!this.isLetterPopupKey()) {
      return this.longPress;
    }
    const c = this.action.value;
    const sym = this.swipeFor(english);
    if (sym === null) {
      return c + c.toUpperCase();
    }
    return c.toUpperCase() + sym + c;
  }

  /** 气泡初始高亮项：字母键带符号时是中间的符号（长按不动抬手即出符号），其余按 longPressInitial */
  popupInitialIndex(english: boolean): number {
    if (this.isLetterPopupKey()) {
      return this.swipeFor(english) !== null ? 1 : 0;
    }
    return this.longPressInitial;
  }
}

export enum KeyboardLayer {
  LETTERS = 'LETTERS',
  SYMBOLS = 'SYMBOLS',
  NUMBER = 'NUMBER',
}

/** 与安卓 KeyboardLayer.entries 同序 */
export const KEYBOARD_LAYERS: KeyboardLayer[] = [KeyboardLayer.LETTERS, KeyboardLayer.SYMBOLS, KeyboardLayer.NUMBER];

/**
 * 当前生效的几何（皮肤 + 用户调节）。安卓定义在 skin/SkinRuntime.kt；皮肤区落地前先放这份最小副本，
 * 字段与默认值逐项照抄。
 */
export class SkinGeometry {
  keyGapHalfDp: number = 2.7;
  edgePadDp: number = 3.4;
  keyRadiusDp: number = 8;
  keyHeightDp: number = 51;
  /** 上下两行之间的间隙；取代「行高 − 键帽高」的隐式推导 */
  rowGapDp: number = 9;
  padTopDp: number = 0;
  swipeActivateDp: number = 16;
  swipeThresholdDp: number = 40;
  cursorStepDp: number = 12;
  barPreeditDp: number = 19;
  barMainRowDp: number = 38;
  /** 键面字号倍率（主字、角标）；用户在外观里调，皮肤文件不写它 */
  labelScale: number = 1;
  /** 行间距由用户固定：true 时键纵向间隙 = rowGapDp，false 时沿用旧推导（行高 − keyHeightDp） */
  rowGapFixed: boolean = false;
}

function f32(x: number): number {
  return Math.fround(x);
}

/** Kotlin Float.coerceIn：min > max 时抛错 */
function coerceIn(v: number, min: number, max: number): number {
  if (min > max) {
    throw new Error(`Cannot coerce value to an empty range: maximum ${max} is less than minimum ${min}.`);
  }
  return v < min ? min : (v > max ? max : v);
}

/**
 * 键盘尺寸（dp）：横竖屏由 Service 按配置注入。面板高度随之联动。
 * 像素换算里的 Float 乘法按 32 位取整，与安卓逐像素一致。
 */
export class KeyboardDimens {
  static rowHeightDp: number = 60;

  /**
   * 第一排键上方额外的留白（dp）。条区与键盘共用底色后，第一排键本身在行内就下移了半个行距，
   * 已经不贴条区，故取 0。保留常量是因为面板都按它算整体高度，日后想调只改这一处。
   */
  static readonly PAD_TOP_DP: number = 0;

  /** 手势起算距离（dp）：滑过它才算「开始滑」（空格移光标、上滑副字符、退格手势共用） */
  static readonly SWIPE_ACTIVATE_DP: number = 16;

  /** 上滑「选中」阈值（dp）：副字符 / 退格气泡的选项都过了它才生效 */
  static readonly SWIPE_THRESHOLD_DP: number = 40;

  /** 空格移光标 / 退格扩选的步进距离（dp） */
  static readonly CURSOR_STEP_DP: number = 12;

  /** 当前生效的几何，由 Service 在构造输入视图前注入；默认值 = 出厂常量 */
  static geometry: SkinGeometry = new SkinGeometry();

  /** 键帽高度的下限（dp）：再矮就没法点了 */
  static readonly MIN_KEY_HEIGHT_DP: number = 36;

  /** 键与键横向间隙的一半（dp）：默认两键之间共 5.4dp */
  static get KEY_GAP_DP(): number {
    return KeyboardDimens.geometry.keyGapHalfDp;
  }

  /** 键区离视图左右边缘的留白（dp） */
  static get EDGE_PAD_DP(): number {
    return KeyboardDimens.geometry.edgePadDp;
  }

  /** 键帽圆角（dp）；实际绘制再按键帽高度钳到半高以内，见 keyRadiusPx */
  static get KEY_RADIUS_DP(): number {
    return KeyboardDimens.geometry.keyRadiusDp;
  }

  /** 键帽高度（dp）：只在行间距未被用户固定时参与 */
  static get KEY_HEIGHT_DP(): number {
    return KeyboardDimens.geometry.keyHeightDp;
  }

  /**
   * 键与键纵向间隙的一半（px）。
   * - 行间距没被固定（默认）：沿用旧推导「行高减键帽高」，至少 2dp；
   * - 行间距被固定：间隙就是它，键帽高 = 行高 − 间隙，并保证键帽不低于 MIN_KEY_HEIGHT_DP、间隙不小于 2dp。
   */
  static keyGapVPx(density: number): number {
    const min = f32(2 * density);
    const rowH = KeyboardDimens.rowHeightPx(density);
    const g = KeyboardDimens.geometry;
    if (!g.rowGapFixed) {
      const raw = f32(rowH - f32(f32(g.keyHeightDp) * density));
      return f32((raw < min ? min : raw) / 2);
    }
    const rawMax = f32(rowH - f32(f32(KeyboardDimens.MIN_KEY_HEIGHT_DP) * density));
    const max = rawMax < min ? min : rawMax;
    return f32(coerceIn(f32(f32(g.rowGapDp) * density), min, max) / 2);
  }

  /** 键帽圆角（px），钳到键帽半高以内（再大就是药丸形，不会画出怪形状） */
  static keyRadiusPx(density: number): number {
    const keyHeight = f32(KeyboardDimens.rowHeightPx(density) - f32(2 * KeyboardDimens.keyGapVPx(density)));
    return coerceIn(f32(f32(KeyboardDimens.geometry.keyRadiusDp) * density), 0, f32(keyHeight / 2));
  }

  /** 条区编码行高度（dp）；横屏收矮 */
  static barPreeditDp: number = 19;

  /** 条区候选行高度（dp） */
  static barMainRowDp: number = 38;

  // ── 像素高度：取整规则只在这里写一份 ──
  // 键盘、条区、面板各自 dp→px 时取整方式不同，整体高度就会差几个像素，展开面板时窗口轻微跳变。
  // 三方都走这三个函数，面板高度 = 条区 + 键盘，恒等于键盘态的整体高度。

  /** 一行的像素高度（先取整，再乘行数：与 KeyboardView 逐行布局一致） */
  static rowHeightPx(density: number): number {
    return Math.trunc(f32(f32(KeyboardDimens.rowHeightDp) * density));
  }

  /** 键盘 rows 行的像素高度 */
  static keyboardHeightPx(density: number, rows: number): number {
    return Math.trunc(f32(f32(f32(KeyboardDimens.PAD_TOP_DP) * density) + KeyboardDimens.rowHeightPx(density) * rows));
  }

  /** 条区的像素高度 */
  static barHeightPx(density: number): number {
    return Math.trunc(f32(f32(KeyboardDimens.barPreeditDp + KeyboardDimens.barMainRowDp) * density));
  }
}

/** 逐字符取副字符：位置越界返回 null（Kotlin `getOrNull`） */
function charAtOrNull(s: string, i: number): string | null {
  return i >= 0 && i < s.length ? s.charAt(i) : null;
}

export class KeyboardLayouts {
  private static cachedQwerty: KeyDef[][] | null = null;
  private static cachedSymbols: KeyDef[][] | null = null;
  private static cachedNumber: KeyDef[][] | null = null;
  private static cachedT9: KeyDef[][] | null = null;

  /**
   * 字符键批量展开。字母键的长按气泡由 KeyDef.popupChars 生成「大写 | 符号 | 小写」，
   * 这里只给非字母键挂上滑字符兼长按。enSwipes 位置对齐，空格 = 英文模式同中文。
   */
  private static charKeys(chars: string, swipes: string = '', enSwipes: string = ''): KeyDef[] {
    const out: KeyDef[] = [];
    for (let i = 0; i < chars.length; i++) {
      const c = chars.charAt(i);
      const swipe = charAtOrNull(swipes, i);
      const en = charAtOrNull(enSwipes, i);
      const k = new KeyDef(c, KeyAction.text(c));
      k.swipeUp = swipe;
      k.enSwipeUp = en !== null && en !== ' ' ? en : null;
      k.longPress = isLetterChar(c) ? '' : (swipe !== null ? swipe : '');
      out.push(k);
    }
    return out;
  }

  private static halfSpacer(): KeyDef {
    return new KeyDef('', KeyAction.SPACER, 0.5);
  }

  private static sideSpacer(): KeyDef {
    return new KeyDef('', KeyAction.SPACER);
  }

  /**
   * 字母层底栏，按豆包默认布局：符号 · 123 · 逗号 · 空格 · 句号 · 中英 · 回车，宽度按实测比例，
   * 总权重 10 与字母行对齐。逗号、句号各占一键：中文里最常用的两个标点，不该藏在合一键的上滑里。
   * **标点一律写 ASCII**（中英形态由 Punct 按模式派生）。
   */
  private static lettersBottomRow(): KeyDef[] {
    return [
      new KeyDef('符号', KeyAction.SYMBOL_PAGE, 1.35).withSpecial(),
      new KeyDef('123', KeyAction.SWITCH_SYMBOLS, 1.15).withSpecial(),
      new KeyDef(',', KeyAction.text(',')).withLongPress(',;:"\'\\'),
      new KeyDef('空格', KeyAction.SPACE, 2.95),
      new KeyDef('.', KeyAction.text('.')).withLongPress('.?!^'),
      new KeyDef('中英', KeyAction.SWITCH_LANG, 1.15).withSpecial(),
      new KeyDef('换行', KeyAction.ENTER, 1.4).withSpecial(),
    ];
  }

  /** 内置 qwerty 主布局（26 键，上滑/长按副字符） */
  static get qwerty(): KeyDef[][] {
    if (KeyboardLayouts.cachedQwerty === null) {
      const row2: KeyDef[] = [KeyboardLayouts.halfSpacer()];
      for (const k of KeyboardLayouts.charKeys('asdfghjkl', '~!@#%"”*?', "     '&  ")) {
        row2.push(k);
      }
      row2.push(KeyboardLayouts.halfSpacer());
      const row3: KeyDef[] = [new KeyDef('⇧', KeyAction.SHIFT, 1.5).withSpecial()];
      for (const k of KeyboardLayouts.charKeys('zxcvbnm', '()-_:;\\', '      /')) {
        row3.push(k);
      }
      row3.push(new KeyDef('⌫', KeyAction.BACKSPACE, 1.5).withSpecial());
      KeyboardLayouts.cachedQwerty = LayoutIds.assign([
        KeyboardLayouts.charKeys('qwertyuiop', '1234567890'),
        row2,
        row3,
        KeyboardLayouts.lettersBottomRow(),
      ]);
    }
    return KeyboardLayouts.cachedQwerty;
  }

  /**
   * 123 层。标点一律写 ASCII，中文模式下显示「：（）…“」等中文形态。第 3 行最后一个是**半角句点**
   * （原样上屏，打小数用）；英文模式下它改出分号，免得一行里两个句点。
   */
  static get symbols(): KeyDef[][] {
    if (KeyboardLayouts.cachedSymbols === null) {
      const row2: KeyDef[] = [];
      for (const k of KeyboardLayouts.charKeys('-/:~()')) {
        row2.push(k);
      }
      row2.push(new KeyDef('^', KeyAction.text('^')).withEnText('_'));
      for (const k of KeyboardLayouts.charKeys('@"\'')) {
        row2.push(k);
      }
      const row3: KeyDef[] = [
        new KeyDef('1234', KeyAction.NUMBER_PAD, 1.5).withSpecial(),
        new KeyDef('.', KeyAction.text('.')),
        new KeyDef(',', KeyAction.text(',')),
        new KeyDef('\\', KeyAction.text('\\')).withEnText('\''),
      ];
      for (const k of KeyboardLayouts.charKeys('?!')) {
        row3.push(k);
      }
      row3.push(new KeyDef('.', KeyAction.commit('.')).withEnText(';'));
      row3.push(new KeyDef('⌫', KeyAction.BACKSPACE, 1.5).withSpecial());
      KeyboardLayouts.cachedSymbols = LayoutIds.assign([
        KeyboardLayouts.charKeys('1234567890'),
        row2,
        row3,
        // 与字母层底行同宽对齐：「返回」正好落在字母层「123」那一格（哪里进、哪里回）；
        // 「1234」在左下，与数字键盘左下的「返回」同位
        [
          new KeyDef('符号', KeyAction.SYMBOL_PAGE, 1.35).withSpecial(),
          new KeyDef('返回', KeyAction.SWITCH_SYMBOLS, 1.15).withSpecial().withAccent(),
          new KeyDef('☺', KeyAction.EMOJI).withSpecial(),
          new KeyDef('空格', KeyAction.SPACE, 5.1),
          new KeyDef('换行', KeyAction.ENTER, 1.4).withSpecial(),
        ],
      ]);
    }
    return KeyboardLayouts.cachedSymbols;
  }

  private static digit(c: string): KeyDef {
    return new KeyDef(c, KeyAction.commit(c), 1.4);
  }

  /**
   * 九宫格数字键盘。左列前三行是**占位空白**：那里由视图画可滚动的符号列；「换行」占两行，
   * 第 4 行同一位置是等宽占位。数字和句点都原样上屏，不经引擎。
   */
  static get number(): KeyDef[][] {
    if (KeyboardLayouts.cachedNumber === null) {
      const sp = (): KeyDef => KeyboardLayouts.sideSpacer();
      const d = (c: string): KeyDef => KeyboardLayouts.digit(c);
      KeyboardLayouts.cachedNumber = LayoutIds.assign([
        [sp(), d('1'), d('2'), d('3'), new KeyDef('⌫', KeyAction.BACKSPACE).withSpecial()],
        [sp(), d('4'), d('5'), d('6'), new KeyDef('空格', KeyAction.SPACE).withSpecial()],
        [sp(), d('7'), d('8'), d('9'), new KeyDef('换行', KeyAction.ENTER).withSpecial().withRowSpan(2)],
        [
          new KeyDef('符号', KeyAction.SYMBOL_PAGE).withSpecial(),
          new KeyDef('返回', KeyAction.SWITCH_SYMBOLS, 1.4).withSpecial().withAccent(),
          d('0'),
          new KeyDef('.', KeyAction.commit('.'), 1.4),
          sp(),
        ],
      ]);
    }
    return KeyboardLayouts.cachedNumber;
  }

  /**
   * 九宫格编码键：上滑出数字；长按气泡同全键盘字母键的排法——左边大写、中间数字（初始选中，
   * 长按不动抬手即出数字）、右边小写，选中即原样上屏
   */
  private static keypad(key: string, label: string, digit: string): KeyDef {
    const k = new KeyDef(label, KeyAction.keypad(key), 1.4);
    k.swipeUp = digit;
    k.longPress = label.toUpperCase() + digit + label.toLowerCase();
    k.longPressInitial = label.length;
    return k;
  }

  /**
   * 九宫格拼音（中文拼音方案在键盘列表里选了九宫格时代替字母层），按主流九键排布：
   * 左列同数字键盘是占位空白，视图在那里画可滚动的标点列；右列 ⌫、重输、0，右下角是换行；
   * 底行 符号、123、空格、中英、换行。`2`-`9` 上滑出数字；「分词」组码时切音节，空闲时在
   * 候选栏列出 @# 等符号（键面 @#）。
   */
  static get t9(): KeyDef[][] {
    if (KeyboardLayouts.cachedT9 === null) {
      const sp = (): KeyDef => KeyboardLayouts.sideSpacer();
      const kp = (key: string, label: string, digit: string): KeyDef => KeyboardLayouts.keypad(key, label, digit);
      KeyboardLayouts.cachedT9 = LayoutIds.assign([
        [sp(), kp('\'', '分词', '1').withLongPress('1', 0), kp('2', 'ABC', '2'),
          kp('3', 'DEF', '3'), new KeyDef('⌫', KeyAction.BACKSPACE).withSpecial()],
        [sp(), kp('4', 'GHI', '4'), kp('5', 'JKL', '5'), kp('6', 'MNO', '6'),
          new KeyDef('重输', KeyAction.CLEAR_INPUT).withSpecial()],
        [sp(), kp('7', 'PQRS', '7'), kp('8', 'TUV', '8'), kp('9', 'WXYZ', '9'),
          new KeyDef('0', KeyAction.commit('0')).withSpecial()],
        [
          new KeyDef('符号', KeyAction.SYMBOL_PAGE).withSpecial(),
          new KeyDef('123', KeyAction.SWITCH_SYMBOLS).withSpecial(),
          new KeyDef('空格', KeyAction.SPACE, 2.2),
          new KeyDef('中英', KeyAction.SWITCH_LANG).withSpecial(),
          new KeyDef('换行', KeyAction.ENTER).withSpecial(),
        ],
      ]);
    }
    return KeyboardLayouts.cachedT9;
  }

  static rows(layer: KeyboardLayer): KeyDef[][] {
    switch (layer) {
      case KeyboardLayer.LETTERS:
        return KeyboardLayouts.qwerty;
      case KeyboardLayer.SYMBOLS:
        return KeyboardLayouts.symbols;
      default:
        return KeyboardLayouts.number;
    }
  }
}
