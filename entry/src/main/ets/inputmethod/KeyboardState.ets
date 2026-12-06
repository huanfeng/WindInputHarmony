// 键盘面板的界面状态。输入法扩展（ImeController）写，面板页（pages/Keyboard）经 AppStorage 读。
//
// 两者在同一进程、同一 ArkTS 运行时里：面板页由 Panel.setUiContent 加载，不是另一个 Ability。
// 数组字段整体替换赋值（不要原地 push）——@StorageLink 只观察第一层属性的赋值。

export const STATE_KEY = 'windKeyboardState';

/** 键盘层：字母 / 数字符号 */
export enum KeyLayer {
  ALPHA = 0,
  NUMBER = 1,
}

/** Shift：关 / 单次 / 锁定 */
export enum ShiftState {
  OFF = 0,
  ONCE = 1,
  LOCKED = 2,
}

@Observed
export class KeyboardState {
  /** 编码栏正文（拼音串 / 五笔码），空 = 不在打字 */
  preedit: string = '';
  /** 当前候选（从第 0 个起的一个窗口） */
  candidates: string[] = [];
  /** 全量候选数：滚到尾部时据此续取 */
  candidateTotal: number = 0;
  /** 高亮候选的绝对下标（空格上屏的目标） */
  selected: number = -1;
  /** 方案短称（五/拼/英） */
  modeLabel: string = '中';
  /** 键按拉丁字母直出：英文方案、英文模式，或宿主直出（密码框等） */
  latinInput: boolean = false;
  /** 当前方案显示名（空格键面） */
  schemaName: string = '';
  layer: KeyLayer = KeyLayer.ALPHA;
  shift: ShiftState = ShiftState.OFF;
  /** 回车键面文字（随输入框的回车动作） */
  enterLabel: string = '换行';
  /** 一次性提示（方案切换等），面板显示片刻后清空 */
  toast: string = '';
  /** 核心是否已就绪（数据拷出 + 构造完成） */
  ready: boolean = false;
}
