// 电脑形态（鸿蒙 PC / 二合一）的候选窗。
//
// 一个输入法同时只能有一个 SOFT_KEYBOARD 类面板（实测：再建一个 FLAG_CANDIDATE 的报 code 1），所以不另建
// 面板：实体键盘打字时把软键盘面板 changeFlag 成 FLAG_CANDIDATE（显隐由输入法自己管、可 moveTo），键盘页
// 换成只贴一张整帧位图（Rust wind-scene，与电脑版同主题同排版）；离开输入框再切回 FLG_FIXED。
//
// 每次组字变化重画一帧，按位图尺寸调面板大小，挪到光标旁（placeWindow）。
import { inputMethodEngine } from '@kit.IMEKit';
import { display } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import type { DesktopCandidateRenderer } from 'libwind_harmony.so';
import { createDesktopRenderer, frameToPixelMap } from './CandidateFrames';
import { DESKTOP_CANDIDATE_KEY, DesktopCandidateModel } from './DesktopCandidateModel';
import {
  CursorRect, DesktopFrame, DesktopLook, PageCandidates, hasContent, placeWindow, renderOpts,
} from './DesktopCandidateLogic';

const DOMAIN = 0x0057;
const TAG = 'WindDesk';

export class DesktopCandidateWindow {
  readonly model: DesktopCandidateModel = new DesktopCandidateModel();
  private panel: inputMethodEngine.Panel | null = null;
  private renderer: DesktopCandidateRenderer | null = null;
  private themeId: string = '';
  private shown: boolean = false;
  private cursor: CursorRect = new CursorRect(0, 0, 0);

  constructor() {
    AppStorage.setOrCreate<DesktopCandidateModel>(DESKTOP_CANDIDATE_KEY, this.model);
  }

  /** 候选窗状态中（面板已切成 FLAG_CANDIDATE） */
  get active(): boolean {
    return this.model.active;
  }

  /** 软键盘面板（建好后由中枢交来） */
  attach(panel: inputMethodEngine.Panel | null): void {
    this.panel = panel;
  }

  /** 面板在、键盘页已加载（之后才能用画布量字，见 HostCanvas）：可以切成候选窗 */
  get ready(): boolean {
    return this.panel !== null && this.model.uiReady;
  }

  /** 光标位置（cursorContextChange：x = 光标左缘，y = 光标底边，px） */
  setCursor(x: number, y: number, height: number): void {
    this.cursor = new CursorRect(x, y, height);
  }

  /** 面板切成候选窗状态；先隐藏，有内容再显示。失败返回 false（照旧用软键盘） */
  activate(): boolean {
    const panel = this.panel;
    if (panel === null || this.model.active) {
      return this.model.active;
    }
    try {
      panel.changeFlag(inputMethodEngine.PanelFlag.FLAG_CANDIDATE);
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, '切换候选窗状态失败：%{public}d %{public}s', err.code, err.message);
      return false;
    }
    this.model.active = true;
    this.shown = true;
    this.hide();
    return true;
  }

  /** 切回软键盘（FLG_FIXED）。面板此时隐藏，下一次 keyboardShow 由系统按固定键盘显示 */
  deactivate(): void {
    const panel = this.panel;
    if (panel === null || !this.model.active) {
      return;
    }
    this.hide();
    this.model.active = false;
    try {
      panel.changeFlag(inputMethodEngine.PanelFlag.FLG_FIXED);
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, '切回软键盘失败：%{public}d %{public}s', err.code, err.message);
    }
  }

  /** 换主题（电脑版内置主题目录名）；同一个不重设 */
  private applyTheme(r: DesktopCandidateRenderer, id: string): void {
    if (id === this.themeId) {
      return;
    }
    try {
      r.setBuiltinTheme(id);
      this.themeId = id;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '候选窗主题「%{public}s」不可用，用 default：%{public}s', id, (e as Error).message);
      if (this.themeId !== 'default') {
        r.setBuiltinTheme('default');
        this.themeId = 'default';
      }
    }
  }

  /** 按当前组字画一帧并显示；没有内容就隐藏 */
  update(frame: DesktopFrame, page: PageCandidates, look: DesktopLook, themeId: string): void {
    const panel = this.panel;
    if (panel === null || !this.model.active) {
      return;
    }
    if (!hasContent(frame, page)) {
      this.hide();
      return;
    }
    if (this.renderer === null) {
      this.renderer = createDesktopRenderer();
    }
    const r = this.renderer;
    this.applyTheme(r, themeId);
    let screenW = 0;
    let screenH = 0;
    try {
      const d = display.getDefaultDisplaySync();
      screenW = d.width;
      screenH = d.height;
    } catch (e) {
      return;
    }
    try {
      let f = r.render(JSON.stringify(renderOpts(frame, page, look, false)));
      let place = placeWindow(this.cursor, f.width, f.height, screenW, screenH);
      if (place.above) {
        // 上方专属布局（编码栏挪到下面贴近光标）：重画再按新尺寸定位
        f = r.render(JSON.stringify(renderOpts(frame, page, look, true)));
        place = placeWindow(this.cursor, f.width, f.height, screenW, screenH);
      }
      hilog.debug(DOMAIN, TAG, '光标 %{public}d,%{public}d h=%{public}d → 窗 %{public}d×%{public}d @%{public}d,%{public}d%{public}s',
        this.cursor.x, this.cursor.bottom, this.cursor.height, f.width, f.height, place.x, place.y,
        place.above ? ' 上方' : '');
      const old = this.model.pixelMap;
      this.model.pixelMap = frameToPixelMap(f);
      this.model.widthPx = f.width;
      this.model.heightPx = f.height;
      if (old !== undefined) {
        old.release();
      }
      panel.resize(f.width, f.height).then(() => panel.moveTo(place.x, place.y)).then(() => {
        if (!this.shown) {
          this.shown = true;
          return panel.show();
        }
        return Promise.resolve();
      }).catch((e: BusinessError) => {
        hilog.warn(DOMAIN, TAG, '候选窗定位 / 显示失败：%{public}d %{public}s', e.code, e.message);
      });
    } catch (e) {
      hilog.error(DOMAIN, TAG, '候选窗渲染失败：%{public}s', (e as Error).message);
    }
  }

  hide(): void {
    if (this.panel === null || !this.shown) {
      return;
    }
    this.shown = false;
    this.panel.hide().catch((e: BusinessError) => {
      hilog.warn(DOMAIN, TAG, '隐藏候选窗失败：%{public}d %{public}s', e.code, e.message);
    });
  }
}
