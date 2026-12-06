// 宿主输入框的编辑操作（安卓 InputConnection 在鸿蒙 InputClient 上的对应实现）。
//
// 对照（安卓 → 鸿蒙）：
//   commitText(text, 1)                       → insertTextSync(text)
//   deleteSurroundingTextInCodePoints(n, 0)   → 先 getForwardSync 换算码元，再 deleteForwardSync
//   deleteSurroundingText(before, after)      → deleteForwardSync(before) + deleteBackwardSync(after)
//     （鸿蒙命名：deleteForward 删光标**前**，deleteBackward 删光标**后**；取文同理 getForward = 光标前）
//   getTextBeforeCursor / getTextAfterCursor  → getForwardSync / getBackwardSync
//   getExtractedText 的选区 / getSurroundingText → selectionChange 回报记下的选区，兜底 getTextIndexAtCursorSync
//   setSelection(start, end)                  → selectByRangeSync({ start, end })
//   sendDownUpKeyEvents(DPAD_*)               → moveCursorSync(Direction)
//   performEditorAction / sendDefaultEditorAction → sendKeyFunction(enterKeyType)
//   performContextMenuAction(selectAll/cut/copy/paste) → sendExtendAction(ExtendAction)
//   setComposingText / finishComposingText    → setPreviewTextSync / finishTextPreviewSync
//   beginBatchEdit / endBatchEdit             → 无对应（鸿蒙没有批处理，逐条执行）
//   getSelectedText                           → 无对应（调用方在建立选区前自己记下选中的文字）
//   sendKeyEvent(Ctrl+Z / Ctrl+Shift+Z)       → 无对应（撤销 / 重做做不到，见 parity）
import { inputMethodEngine } from '@kit.IMEKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { utf16LengthOfLastCodePoints } from '../service/EditorText';

const DOMAIN = 0x0057;
const TAG = 'WindIme';

export class Selection {
  start: number;
  end: number;

  constructor(start: number, end: number) {
    this.start = start;
    this.end = end;
  }
}

export class EditorBridge {
  private client: inputMethodEngine.InputClient | null = null;
  /** 最近一次 selectionChange 回报的选区（绝对下标，UTF-16 码元）；-1 = 没收到过 */
  private selStart: number = -1;
  private selEnd: number = -1;
  /** 我们自己最近一次改动输入框的时刻：此后片刻内的光标回报多半是它引起的，不算「用户点了输入框」 */
  lastOwnEditMs: number = 0;

  get connected(): boolean {
    return this.client !== null;
  }

  attach(client: inputMethodEngine.InputClient): void {
    this.client = client;
    this.selStart = -1;
    this.selEnd = -1;
  }

  detach(): void {
    this.client = null;
    this.selStart = -1;
    this.selEnd = -1;
  }

  editorAttribute(): inputMethodEngine.EditorAttribute | null {
    if (this.client === null) {
      return null;
    }
    try {
      return this.client.getEditorAttributeSync();
    } catch (e) {
      this.warn('读输入框属性', e as BusinessError);
      return null;
    }
  }

  /** KeyboardDelegate 'selectionChange' 回报 */
  onSelectionChange(newBegin: number, newEnd: number): void {
    this.selStart = Math.min(newBegin, newEnd);
    this.selEnd = Math.max(newBegin, newEnd);
  }

  private warn(what: string, e: BusinessError): void {
    hilog.warn(DOMAIN, TAG, '%{public}s失败：%{public}d %{public}s', what, e.code, e.message);
  }

  private markEdit(): void {
    this.lastOwnEditMs = Date.now();
  }

  commitText(text: string): void {
    if (this.client === null || text.length === 0) {
      return;
    }
    try {
      this.markEdit();
      this.client.insertTextSync(text);
    } catch (e) {
      this.warn('上屏', e as BusinessError);
    }
  }

  /** 删光标前 count 个**码点**（核心按字符计数；deleteForward 的单位是 UTF-16 码元，增补平面字符会删半个） */
  deleteBeforeCodePoints(count: number): void {
    if (this.client === null || count <= 0) {
      return;
    }
    const before = this.textBefore(count * 2);
    this.deleteBefore(utf16LengthOfLastCodePoints(before, count));
  }

  /** 删光标前 units 个 UTF-16 码元（有选区时宿主先删选区） */
  deleteBefore(units: number): void {
    if (this.client === null || units <= 0) {
      return;
    }
    try {
      this.markEdit();
      this.client.deleteForwardSync(units);
    } catch (e) {
      this.warn('删除', e as BusinessError);
    }
  }

  deleteAfter(units: number): void {
    if (this.client === null || units <= 0) {
      return;
    }
    try {
      this.markEdit();
      this.client.deleteBackwardSync(units);
    } catch (e) {
      this.warn('向后删除', e as BusinessError);
    }
  }

  textBefore(n: number): string {
    if (this.client === null || n <= 0) {
      return '';
    }
    try {
      return this.client.getForwardSync(n);
    } catch (e) {
      return '';
    }
  }

  textAfter(n: number): string {
    if (this.client === null || n <= 0) {
      return '';
    }
    try {
      return this.client.getBackwardSync(n);
    } catch (e) {
      return '';
    }
  }

  /** 光标的绝对下标；取不到为 -1 */
  cursorIndex(): number {
    if (this.client === null) {
      return -1;
    }
    try {
      return this.client.getTextIndexAtCursorSync();
    } catch (e) {
      return -1;
    }
  }

  /**
   * 当前选区（安卓 selectionOf / getExtractedText 的选区）。回报的选区一端与光标对得上就用它，
   * 否则当作没有选区、落在光标处（回报滞后时宁可按光标算）。取不到返回 null。
   */
  selection(): Selection | null {
    const cur = this.cursorIndex();
    if (cur < 0) {
      return this.selStart >= 0 ? new Selection(this.selStart, this.selEnd) : null;
    }
    if (this.selStart >= 0 && (this.selStart === cur || this.selEnd === cur)) {
      return new Selection(this.selStart, this.selEnd);
    }
    return new Selection(cur, cur);
  }

  setSelection(start: number, end: number): void {
    if (this.client === null) {
      return;
    }
    try {
      this.client.selectByRangeSync({ start: start, end: end } as inputMethodEngine.Range);
      // 选区回报是异步的：先按我们设的记下，后续回报会覆盖
      this.selStart = Math.min(start, end);
      this.selEnd = Math.max(start, end);
    } catch (e) {
      this.warn('设选区', e as BusinessError);
    }
  }

  /**
   * 相对移动光标（正右负左），单位 UTF-16 码元（核心 MoveCursor，如自动配对后退回一对引号之间）。
   * 安卓取 getExtractedText 的绝对位置再 setSelection；鸿蒙紧跟在 insertText 之后读光标
   * （getTextIndexAtCursor / selectionChange）拿到的还是插入前的位置，按它设绝对选区会落空。
   * 方向键是相对移动、与插入走同一条通道按序执行，不依赖光标回报，所以直接连发方向键。
   */
  moveCursor(delta: number): void {
    if (this.client === null || delta === 0) {
      return;
    }
    this.markEdit();
    this.moveCursorByKeys(delta);
  }

  /** 连发方向键（安卓 sendDownUpKeyEvents(DPAD_LEFT / RIGHT) × n） */
  moveCursorByKeys(delta: number): void {
    if (this.client === null) {
      return;
    }
    const dir = delta < 0 ? inputMethodEngine.Direction.CURSOR_LEFT : inputMethodEngine.Direction.CURSOR_RIGHT;
    try {
      for (let i = 0; i < Math.abs(delta); i++) {
        this.client.moveCursorSync(dir);
      }
    } catch (e) {
      this.warn('移光标', e as BusinessError);
    }
  }

  moveCursorDir(dir: inputMethodEngine.Direction): void {
    if (this.client === null) {
      return;
    }
    try {
      this.client.moveCursorSync(dir);
    } catch (e) {
      this.warn('移光标', e as BusinessError);
    }
  }

  /** 回车动作（发送 / 搜索 / 下一项…）：只有异步版，不等结果 */
  sendEnterAction(enterKeyType: number): void {
    if (this.client === null) {
      return;
    }
    this.client.sendKeyFunction(enterKeyType).catch((e: BusinessError) => this.warn('回车动作', e));
  }

  /** 全选 / 剪切 / 复制 / 粘贴（安卓 performContextMenuAction） */
  sendExtend(action: inputMethodEngine.ExtendAction): void {
    if (this.client === null) {
      return;
    }
    this.markEdit();
    this.client.sendExtendAction(action).catch((e: BusinessError) => this.warn('编辑动作', e));
  }

  /** 宿主内联组合（安卓 setComposingText）；不支持预览文本的输入框抛错，返回 false */
  /**
   * 整体替换预览区（安卓 setComposingText）。range 是「替换哪一段」不是光标：{-1, -1} = 换掉整个预览区；
   * 传成 {n, n} 会在 n 处插入，编码越叠越长（e2e [40]）。鸿蒙不能把光标放进预览区中间，光标在预览末尾。
   */
  setPreview(text: string): boolean {
    if (this.client === null) {
      return false;
    }
    try {
      this.markEdit();
      this.client.setPreviewTextSync(text, { start: -1, end: -1 } as inputMethodEngine.Range);
      return true;
    } catch (e) {
      return false;
    }
  }

  finishPreview(): void {
    if (this.client === null) {
      return;
    }
    try {
      this.client.finishTextPreviewSync();
    } catch (e) {
      // 没有预览文本时报错，无害
    }
  }
}
