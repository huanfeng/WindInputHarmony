// 「同步密钥」区块的纯逻辑（移植自安卓 settings/SyncKeyModel.kt）：同一把密钥既是数据同步的加密密钥，
// 也决定设备互联的圈子。格式与弱密钥的权威校验在核心，这里只做本地即时预检与错误子串到界面动作的映射。
//
// Kotlin 的 `object SyncKeyModel` 在这里是模块级导出；sealed 类用带 kind 的类族。
// 与 SyncModel 互相引用（向导建库、重置要用预检），两边都只在函数里用对方，加载次序无关。

import { JsonObject, jsonBool, parseJsonObject } from '../../common/Json';
import { failureText, KeyState, maskKey } from './SyncModel';

export const TITLE = '同步密钥';
export const DESC = '加密同步与互联的全部内容';
export const CHANGE_TITLE = '更换';
export const CHANGE_BTN = '更换';
export const PAGE_HINT = '加密同步与互联的全部内容';
export const INFO = '密钥相同的设备属于同一个圈；数据同步与设备互联共用这把密钥。' +
  '它能解开你的同步数据，请离线保存，不要发给他人；丢失后已同步的数据将无法解开。';
export const OWN_TITLE = '本机密钥';
export const COPY_ROW = '复制密钥';
export const CIRCLE_ROW = '互通圈';
export const SAVE_NOTE = '请离线保存，丢失后已同步的数据无法解开';
export const LOADING = '正在读取…';
export const USE_OTHER = '使用其他密钥…';
export const USE_EXISTING = '使用已有密钥…';
export const GENERATE_ROW = '生成密钥';
export const GENERATE_DESC = '本机随机生成，不碰存储';
export const RESET_ROW = '重置远端';
export const RESET_ROW_DESC = '本机已在用同步库，换密钥要清空远端';
export const NONE_DESC = '还没有密钥';
export const COPY_TOAST = '密钥能解开你的同步数据，勿发给他人';
export const GENERATE = '生成';
export const SPECIFY = '指定密钥…';
export const DIALOG_HINT = '粘贴 52 字符的同步密钥，空格与连字符会自动忽略。密钥相同的设备会进入同一个圈。';
export const LEAVE_CIRCLE_TITLE = '离开当前互联圈';
export const LEAVE_CIRCLE_TEXT = '设置后本机会离开当前互通圈，与原来圈里的设备不再互通。';
export const LOCKED_NOTE = '本机已在用同步库，换密钥要走「重置远端」；它会清空远端数据，不能直接改。';
export const LOCKED_GO = '去重置远端';
export const SAME_TEXT = '与本机现用的密钥相同，无需更改';
export const SET_OK = '已设置同步密钥';
export const RESET_KEY_LABEL = '使用指定密钥（可选，留空则随机生成）';
export const RESET_KEY_HINT = '指定后，其他设备粘贴这把密钥即可加入新库。';
export const OWN_KEY = '使用已有密钥';
export const OWN_KEY_HINT = '粘贴一把已有的同步密钥来建库，不再随机生成。';

/** 密钥应有的字符数（base32，无连字符） */
export const KEY_CHARS = 52;

// 核心错误里的识别片段（错误是纯字符串，按子串识别）
export const FRAG_LOCKED = '重置远端';
export const FRAG_CONFIRM = 'confirm_leave_circle';
export const FRAG_WEAK = '太规律';
export const FRAG_LEN = '同步密钥长度不对';
export const FRAG_CHARS = '同步密钥含非法字符';

/** 区块出现的条件：数据同步开着、设备互联总开关开着，或本机已有密钥 */
export function visible(dataSyncOn: boolean, hubOn: boolean, state: KeyState): boolean {
  return dataSyncOn || hubOn || state !== KeyState.NONE;
}

/** 各状态下可用的操作 */
export class KeyActions {
  readonly reveal: boolean;
  readonly copy: boolean;
  readonly generate: boolean;
  /** 直接指定（`set_key`） */
  readonly specify: boolean;
  /** 已锁定：指定密钥只能走「重置远端」 */
  readonly specifyViaReset: boolean;

  constructor(reveal: boolean, copy: boolean, generate: boolean, specify: boolean, specifyViaReset: boolean) {
    this.reveal = reveal;
    this.copy = copy;
    this.generate = generate;
    this.specify = specify;
    this.specifyViaReset = specifyViaReset;
  }
}

export function actions(state: KeyState): KeyActions {
  switch (state) {
    case KeyState.NONE:
      return new KeyActions(false, false, true, true, false);
    case KeyState.LOCKED:
      return new KeyActions(true, true, false, false, true);
    default:
      return new KeyActions(true, true, false, true, false);
  }
}

/** 「服务器」卡里条目的说明：没有密钥时说没有，其余用统一描述 */
export function entryDesc(state: KeyState): string {
  return state === KeyState.NONE ? NONE_DESC : DESC;
}

/** 「更换」卡里的行 */
export enum ChangeRow { GENERATE, SPECIFY, RESET }

/** 没密钥：生成或用已有的；有密钥：用其他的；已锁定：只能重置远端 */
export function changeRows(state: KeyState): ChangeRow[] {
  switch (state) {
    case KeyState.NONE:
      return [ChangeRow.GENERATE, ChangeRow.SPECIFY];
    case KeyState.LOCKED:
      return [ChangeRow.RESET];
    default:
      return [ChangeRow.SPECIFY];
  }
}

/** 密钥遮罩（沿用「查看…」页的样式） */
export function mask(key: string): string {
  return maskKey(key);
}

/** 显示用的完整密钥：去掉原有分隔，每 4 位一组、空格隔开（窄屏可在组间换行）；复制仍用原串 */
export function grouped(key: string): string {
  const s = key.replace(/[^\p{L}\p{Nd}]/gu, '');
  const out: string[] = [];
  for (let i = 0; i < s.length; i += 4) {
    out.push(s.substring(i, i + 4));
  }
  return out.join(' ');
}

/** 预检结果：CheckOk 带整理后的 52 字符大写串 */
export abstract class KeyCheck {
  readonly kind: string;

  constructor(kind: string) {
    this.kind = kind;
  }
}

export class CheckOk extends KeyCheck {
  key: string;

  constructor(key: string) {
    super('ok');
    this.key = key;
  }
}

export class CheckBad extends KeyCheck {
  reason: string;

  constructor(reason: string) {
    super('bad');
    this.reason = reason;
  }
}

/** 去掉空白与各种连字符、转大写，再查长度与字符集（base32：A-Z、2-7）；弱密钥由核心判定 */
export function precheck(input: string): KeyCheck {
  const norm = input.replace(/[\s\u001C-\u001F\u0085\-－—–]/g, '').toUpperCase();
  if (norm.length === 0) {
    return new CheckBad('请粘贴同步密钥');
  }
  if (!/^[A-Z2-7]+$/.test(norm)) {
    return new CheckBad(FRAG_CHARS);
  }
  if (norm.length !== KEY_CHARS) {
    return new CheckBad(FRAG_LEN + '（应为 ' + KEY_CHARS + ' 个字符，现在 ' + norm.length + ' 个）');
  }
  return new CheckOk(norm);
}

/** 点「指定」后该做什么 */
export abstract class SpecifyPlan {
  readonly kind: string;

  constructor(kind: string) {
    this.kind = kind;
  }
}

export class SpecifyInvalid extends SpecifyPlan {
  reason: string;

  constructor(reason: string) {
    super('invalid');
    this.reason = reason;
  }
}

/** 直接发 `set_key` */
export class SpecifySend extends SpecifyPlan {
  key: string;
  confirm: boolean;

  constructor(key: string, confirm: boolean) {
    super('send');
    this.key = key;
    this.confirm = confirm;
  }
}

/** 在互联圈里：先问「离开当前互联圈」，确认后带 confirm 发 */
export class SpecifyAskLeave extends SpecifyPlan {
  key: string;

  constructor(key: string) {
    super('ask_leave');
    this.key = key;
  }
}

/** 已锁定：不直调 `set_key`，带着密钥去「重置远端」 */
export class SpecifyToReset extends SpecifyPlan {
  key: string;

  constructor(key: string) {
    super('to_reset');
    this.key = key;
  }
}

export function planSpecify(state: KeyState, input: string): SpecifyPlan {
  const c = precheck(input);
  if (c instanceof CheckBad) {
    return new SpecifyInvalid((c as CheckBad).reason);
  }
  const key = (c as CheckOk).key;
  switch (state) {
    case KeyState.LOCKED:
      return new SpecifyToReset(key);
    case KeyState.CIRCLE:
      return new SpecifyAskLeave(key);
    default:
      return new SpecifySend(key, false);
  }
}

export function setKeyArgs(key: string, confirm: boolean): string {
  const o: JsonObject = {};
  o['key'] = key;
  if (confirm) {
    o['confirm'] = true;
  }
  return JSON.stringify(o);
}

/** 向导建库：给了密钥就用它，没给（空）由核心随机生成 */
export function createKeyArgs(key: string | null): string {
  const o: JsonObject = {};
  if (key !== null && key.length > 0) {
    o['key'] = key;
  }
  return JSON.stringify(o);
}

/** 重置远端的参数：confirm 恒带，指定的密钥可空（空 = 随机） */
export function resetArgs(key: string | null): string {
  const o: JsonObject = {};
  o['confirm'] = true;
  if (key !== null && key.length > 0) {
    o['key'] = key;
  }
  return JSON.stringify(o);
}

/** 重置页里的指定密钥输入：留空合法，非空要过预检；返回整理后的密钥（空串 = 随机）或错误 */
export function resetKeyCheck(input: string): KeyCheck {
  return input.trim().length === 0 ? new CheckOk('') : precheck(input);
}

/** 核心失败文案对应的界面动作 */
export enum KeyFail { LOCKED, NEED_CONFIRM, WEAK, FORMAT, OTHER }

export function classify(error: string): KeyFail {
  if (error.includes(FRAG_CONFIRM)) {
    return KeyFail.NEED_CONFIRM;
  }
  if (error.includes(FRAG_WEAK)) {
    return KeyFail.WEAK;
  }
  if (error.includes(FRAG_LEN) || error.includes(FRAG_CHARS)) {
    return KeyFail.FORMAT;
  }
  return error.includes(FRAG_LOCKED) ? KeyFail.LOCKED : KeyFail.OTHER;
}

/** `set_key` 回执：same 为真说明与现用密钥一致、什么都没改 */
export function setResultText(reply: string | null): string {
  const o = reply !== null ? parseJsonObject(reply) : null;
  return o !== null && jsonBool(o, 'same') ? SAME_TEXT : SET_OK;
}

/** 失败提示：核心文案原样显示（带动作名前缀的通用格式交给 failureText） */
export function failText(error: string): string {
  return failureText('指定同步密钥', error).first;
}
