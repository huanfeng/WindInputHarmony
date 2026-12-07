// 电脑形态（鸿蒙 PC / 二合一）的工具栏：输入法的 STATUS_BAR 面板（一个输入法可另有一个，实测能建、能浮在应用
// 窗口上），页面 pages/DesktopToolbar。格与配置同电脑版（ui.toolbar.visible / items），可拖动，位置记在
// 输入法进程的偏好里。
//
// 面板 show 要在绑定了输入框之后（inputStart 之前调报 12800003），由中枢在 keyboardShow / 开始实体键盘打字时调。
import { inputMethodEngine } from '@kit.IMEKit';
import { display } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import type InputMethodExtensionContext from '@ohos.InputMethodExtensionContext';
import { ToolbarAnchor, ToolbarCell, ToolbarPos, toolbarAnchorOf, toolbarClamp, toolbarPlace } from './DesktopToolbarLogic';
import { DESKTOP_TOOLBAR_KEY, DesktopToolbarModel, toolbarHeightVp, toolbarWidthVp } from './DesktopToolbarModel';

const DOMAIN = 0x0057;
const TAG = 'WindDesk';
/** 拿不到可用区时按这么高的任务栏让（px） */
const FALLBACK_BOTTOM_INSET_PX = 160;

export class DesktopToolbar {
  readonly model: DesktopToolbarModel = new DesktopToolbarModel();
  private panel: inputMethodEngine.Panel | null = null;
  private creating: boolean = false;
  private shown: boolean = false;
  private density: number = 1;
  private bottomInset: number = FALLBACK_BOTTOM_INSET_PX;
  /** 拖到的位置（离可用区右下角，vp）；null = 默认贴右下角 */
  private anchor: ToolbarAnchor | null = null;
  private pos: ToolbarPos = { x: 0, y: 0 };
  private dragStart: ToolbarPos = { x: 0, y: 0 };
  /** 最近一次显示时的面板与屏幕尺寸（px）：拖动时据此钳在可用区内 */
  private w: number = 0;
  private h: number = 0;
  private sw: number = 0;
  private sh: number = 0;
  private onMoved: (a: ToolbarAnchor) => void;

  constructor(saved: ToolbarAnchor | null, onMoved: (a: ToolbarAnchor) => void) {
    this.anchor = saved;
    this.onMoved = onMoved;
    AppStorage.setOrCreate<DesktopToolbarModel>(DESKTOP_TOOLBAR_KEY, this.model);
  }

  create(ability: inputMethodEngine.InputMethodAbility, context: InputMethodExtensionContext): void {
    if (this.panel !== null || this.creating) {
      return;
    }
    this.creating = true;
    try {
      const d = display.getDefaultDisplaySync();
      this.density = d.densityPixels;
      d.getAvailableArea().then((r: display.Rect) => {
        this.bottomInset = Math.max(0, d.height - (r.top + r.height));
        // 先按默认任务栏高显示过的：按实测的可用区重放
        this.replace();
      }).catch(() => {
        // 拿不到就按默认任务栏高
      });
    } catch (e) {
      // 用默认
    }
    const info: inputMethodEngine.PanelInfo = { type: inputMethodEngine.PanelType.STATUS_BAR };
    ability.createPanel(context, info).then((p: inputMethodEngine.Panel) => {
      this.panel = p;
      return p.setUiContent('pages/DesktopToolbar');
    }).then(() => {
      this.creating = false;
    }).catch((e: BusinessError) => {
      this.creating = false;
      hilog.error(DOMAIN, TAG, '创建工具栏面板失败：%{public}d %{public}s', e.code, e.message);
    });
  }

  destroy(ability: inputMethodEngine.InputMethodAbility): void {
    const p = this.panel;
    this.panel = null;
    if (p !== null) {
      ability.destroyPanel(p).catch((e: BusinessError) => {
        hilog.warn(DOMAIN, TAG, '销毁工具栏面板失败：%{public}d %{public}s', e.code, e.message);
      });
    }
  }

  /** 按格刷新并显示（尺寸随格数变） */
  show(cells: ToolbarCell[], dark: boolean): void {
    const p = this.panel;
    if (p === null) {
      return;
    }
    const sizeChanged = cells.length !== this.model.cells.length;
    this.model.cells = cells;
    this.model.dark = dark;
    if (this.shown && !sizeChanged) {
      return;
    }
    const w = Math.round(toolbarWidthVp(cells.length) * this.density);
    const h = Math.round(toolbarHeightVp() * this.density);
    let sw = 0;
    let sh = 0;
    try {
      const d = display.getDefaultDisplaySync();
      sw = d.width;
      sh = d.height;
    } catch (e) {
      return;
    }
    this.w = w;
    this.h = h;
    this.sw = sw;
    this.sh = sh;
    this.pos = toolbarPlace(this.anchor, w, h, sw, sh, this.bottomInset, this.density);
    const at = this.pos;
    p.resize(w, h).then(() => p.moveTo(at.x, at.y)).then(() => p.show()).then(() => {
      this.shown = true;
    }).catch((e: BusinessError) => {
      hilog.warn(DOMAIN, TAG, '显示工具栏失败：%{public}d %{public}s', e.code, e.message);
    });
  }

  /** 已显示时按当前尺寸与可用区重放 */
  private replace(): void {
    const p = this.panel;
    if (p === null || !this.shown) {
      return;
    }
    this.pos = toolbarPlace(this.anchor, this.w, this.h, this.sw, this.sh, this.bottomInset, this.density);
    p.moveTo(this.pos.x, this.pos.y).catch(() => {
      // 下次显示再放
    });
  }

  hide(): void {
    const p = this.panel;
    if (p === null || !this.shown) {
      return;
    }
    this.shown = false;
    p.hide().catch((e: BusinessError) => {
      hilog.warn(DOMAIN, TAG, '隐藏工具栏失败：%{public}d %{public}s', e.code, e.message);
    });
  }

  /** 拖动：开始时记下起点，过程中按位移（px）挪，松手记住位置 */
  dragBegin(): void {
    this.dragStart = { x: this.pos.x, y: this.pos.y };
  }

  dragMove(dx: number, dy: number): void {
    const p = this.panel;
    if (p === null) {
      return;
    }
    const to: ToolbarPos = { x: this.dragStart.x + dx, y: this.dragStart.y + dy };
    this.pos = toolbarClamp(to, this.w, this.h, this.sw, this.sh, this.bottomInset);
    p.moveTo(this.pos.x, this.pos.y).catch(() => {
      // 拖动中的单次失败无碍
    });
  }

  dragEnd(): void {
    const a = toolbarAnchorOf(this.pos, this.w, this.h, this.sw, this.sh, this.bottomInset, this.density);
    this.anchor = a;
    this.onMoved(a);
  }
}
