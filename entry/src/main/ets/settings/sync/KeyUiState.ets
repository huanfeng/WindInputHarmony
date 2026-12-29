// 「同步密钥」子页的更换状态（移植自安卓 settings/SyncKeyCard.kt 的 KeyUi）：粘贴密钥的对话框、生成、
// 离开互通圈的确认、转去重置远端。密钥的显示与复制用 SyncUiState 的 exportedKey / copyKey，这里只管更换。
// 步骤：open → submit →（在圈里先确认）→ set_key；已锁定的不直调 set_key，带着密钥去重置远端。

import {
  classify, CHANGE_BTN, failText, KeyFail, LEAVE_CIRCLE_TEXT, LEAVE_CIRCLE_TITLE, planSpecify, setKeyArgs,
  setResultText, SpecifyAskLeave, SpecifyInvalid, SpecifyPlan, SpecifySend, SpecifyToReset, USE_EXISTING, USE_OTHER,
} from './SyncKeyModel';
import { ReplyDone } from './ClipUiState';
import { CommandStep, failureText, KeyState, SyncStatus, SyncStep } from './SyncModel';

/** 宿主（SyncUiState）给密钥页的能力 */
export interface KeyHost {
  busy: boolean;
  status: SyncStatus;
  runSteps(steps: SyncStep[], done: ReplyDone): void;
  say(text: string, error: boolean): void;
  /** 更换 / 生成后重读密钥 */
  reloadKey(): void;
  openReset(prefillKey: string): void;
  confirm(title: string, text: string, confirmText: string, danger: boolean, onConfirm: () => void,
    onDismiss: () => void): void;
}

export class KeyUiState {
  private host: KeyHost | null = null;

  /** 粘贴密钥的对话框开着（离开互通圈的确认在问时先收起，见 dialogOpen） */
  editing: boolean = false;
  input: string = '';
  err: string = '';
  /** 等「离开互通圈」确认的密钥；非空时确认框开着 */
  leaveKey: string = '';

  bind(host: KeyHost): void {
    this.host = host;
  }

  dispose(): void {
    this.reset();
  }

  get dialogOpen(): boolean {
    return this.editing && this.leaveKey.length === 0;
  }

  /** 打开粘贴密钥的对话框 */
  open(): void {
    this.reset();
    this.editing = true;
  }

  /** 关掉对话框并清掉输入（对话框「取消」也用它） */
  reset(): void {
    this.input = '';
    this.err = '';
    this.leaveKey = '';
    this.editing = false;
  }

  edit(v: string): void {
    this.input = v;
    this.err = '';
  }

  /** 对话框「更换」可点 */
  get submitEnabled(): boolean {
    return this.host !== null && !this.host.busy && this.input.trim().length > 0;
  }

  /** 生成（只有没密钥时）：本机随机生成，不碰存储 */
  generate(): void {
    const h = this.host;
    if (h === null || h.busy) {
      return;
    }
    h.runSteps([new CommandStep('create_key_local')], (r: string[] | null, e: string | null): void => {
      if (e !== null) {
        h.say(failureText('生成同步密钥', e).first, true);
      } else {
        h.reloadKey();
      }
    });
  }

  submit(): void {
    const h = this.host;
    if (h === null) {
      return;
    }
    const p: SpecifyPlan = planSpecify(h.status.keyState, this.input);
    if (p instanceof SpecifyInvalid) {
      this.err = (p as SpecifyInvalid).reason;
    } else if (p instanceof SpecifyToReset) {
      this.toReset((p as SpecifyToReset).key);
    } else if (p instanceof SpecifyAskLeave) {
      this.err = '';
      this.askLeave((p as SpecifyAskLeave).key);
    } else {
      const s = p as SpecifySend;
      this.send(s.key, s.confirm);
    }
  }

  private toReset(key: string): void {
    this.reset();
    if (this.host !== null) {
      this.host.openReset(key);
    }
  }

  private askLeave(key: string): void {
    if (this.host === null) {
      return;
    }
    this.leaveKey = key;
    this.host.confirm(LEAVE_CIRCLE_TITLE, LEAVE_CIRCLE_TEXT, CHANGE_BTN, true, (): void => this.confirmLeave(),
      (): void => this.dismissLeave());
  }

  dismissLeave(): void {
    this.leaveKey = '';
  }

  confirmLeave(): void {
    const k = this.leaveKey;
    if (k.length === 0) {
      return;
    }
    this.leaveKey = '';
    this.send(k, true);
  }

  private send(key: string, confirm: boolean): void {
    const h = this.host;
    if (h === null || h.busy) {
      return;
    }
    h.runSteps([new CommandStep('set_key', setKeyArgs(key, confirm))], (r: string[] | null, e: string | null): void => {
      if (e === null) {
        this.reset();
        h.say(setResultText(r !== null && r.length > 0 ? r[0] : null), false);
        h.reloadKey();
        return;
      }
      switch (classify(e)) {
        case KeyFail.NEED_CONFIRM:
          // 状态已变：本机其实在圈里，补问一次
          this.askLeave(key);
          break;
        case KeyFail.LOCKED:
          // 状态已变：本机已锁定，转去重置远端
          this.toReset(key);
          break;
        default:
          this.err = failText(e);
          break;
      }
    });
  }
}

/** 「更换」卡里指定密钥那一行的标题；对话框标题去掉末尾的省略号 */
export function specifyTitle(state: KeyState): string {
  return state === KeyState.NONE ? USE_EXISTING : USE_OTHER;
}

export function specifyDialogTitle(state: KeyState): string {
  return specifyTitle(state).replace(/…$/, '');
}
