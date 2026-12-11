// 方案分区界面层用到的文案与小算法（纯逻辑，host 可测）。对应安卓里夹在 Composable 中间的纯函数：
// SchemeCopyDialog.kt 的 copyResultText、SchemeImport.kt 的 brief / deleteScheme 结果文案 / 删除行副标题、
// SchemeSettingsScreen.kt 的 groupSummary、SchemeListUi.kt 的 DragReorderColumn 换位判据。
// 拆出来是为了界面层只剩接线，文案与换位规则有单测盯着。

import { CopyFailure, CopyResult } from './SchemeCopy';
import { ItemValues } from './ItemValues';
import { SettingItem } from './SettingsManifest';
import { KEY_SENTENCE, KEY_SPLIT, SchemaSettingItem } from './SchemaDetailSection';
import { SchemeGroup, SchemeGroupKind, groupMaster } from './SchemeSettingsScreen';

/** 复制结果提示：成功几个、哪些失败及原因 */
export function copyResultText(r: CopyResult): string {
  const parts: string[] = [];
  if (r.copied.length > 0) {
    parts.push('已复制到 ' + r.copied.join('、'));
  }
  if (r.failed.length > 0) {
    parts.push(r.failed.map((f: CopyFailure): string => f.name + ' 失败：' + f.reason).join('；'));
  }
  return parts.join('\n');
}

/** 文件清单只列前几个，其余写「等」 */
export function brief(items: string[], max: number = 3): string {
  return items.length <= max ? items.join('、') : items.slice(0, max).join('、') + ' 等';
}

/** 删除 / 恢复自带版本成功后的提示；schemaIds 为空 = 被别的方案引用，核心什么都没删 */
export function deleteResultText(id: string, restore: boolean, schemaIds: string[], restoredBuiltin: number,
  keptShared: number): string {
  if (schemaIds.length === 0) {
    return '「' + id + '」仍被其它方案使用，未删除。请先删除依赖它的方案';
  }
  const head = restore ? '已恢复自带版本' : '已删除';
  const notes: string[] = [];
  if (restoredBuiltin > 0) {
    notes.push('同时恢复了 ' + restoredBuiltin + ' 个被遮住的自带文件');
  }
  if (keptShared > 0) {
    notes.push(keptShared + ' 个共享文件因被其它方案使用而保留');
  }
  return notes.length === 0 ? head : head + '，' + notes.join('；');
}

/** 方案设置页最下方「删除方案 / 恢复自带版本」行的副标题 */
export function removalSummary(busy: boolean, restore: boolean, label: string): string {
  if (busy) {
    return '正在处理其它方案操作，请稍候';
  }
  if (restore) {
    return '你导入的文件覆盖了自带方案，点此回到自带版本';
  }
  return '删除「' + label + '」及它的词库文件';
}

/** 删除确认框正文 */
export function removalConfirmText(restore: boolean, label: string): string {
  const head = restore
    ? '将删除你导入的「' + label + '」覆盖文件，回到应用自带的版本。'
    : '将删除「' + label + '」及它的词库文件，不能撤销。其它方案还在用的文件会保留。';
  return head + '\n若开启了方案同步，其它设备上的这个方案也会随同步删除。';
}

/** 导入完成面板的首行 */
export function importDoneText(imported: number, skipped: number): string {
  return '已写入 ' + imported + ' 个文件' + (skipped > 0 ? '，跳过 ' + skipped + ' 个已存在的' : '');
}

/** 方案设置第一屏每组一行的副标题 */
export function groupSummary(g: SchemeGroup, form: ItemValues, t9Enabled: boolean, schemeName: string,
  props: SchemaSettingItem[], memberNames: string[]): string {
  if (g.kind === SchemeGroupKind.FORM || g.kind === SchemeGroupKind.AUX) {
    const master = groupMaster(g.items);
    if (master !== null) {
      return form.bool(master) ? '已开启' : '未开启';
    }
    return g.items.slice(0, 3).map((it: SettingItem): string => it.title).join(' · ');
  }
  if (g.kind === SchemeGroupKind.T9) {
    return t9Enabled ? '已开启：键盘列表里有「' + schemeName + ' · 九宫格」' : '未开启';
  }
  if (g.kind === SchemeGroupKind.DICTS) {
    return '本方案的扩展词库开关';
  }
  if (g.kind === SchemeGroupKind.BEHAVIOR) {
    return '标点、命令短语';
  }
  if (g.kind === SchemeGroupKind.SENTENCE) {
    const s = props.find((p: SchemaSettingItem): boolean => p.key === KEY_SENTENCE);
    return s !== undefined && s.value === 'true' ? '已开启' : '未开启';
  }
  if (g.kind === SchemeGroupKind.SPLIT) {
    const s = props.find((p: SchemaSettingItem): boolean => p.key === KEY_SPLIT);
    return s !== undefined && s.value === 'true' ? '已开启' : '未开启';
  }
  return memberNames.join(' · ');
}

/** 拖动排序的一步：换位后的顺序与折算后的偏移 */
export class DragStep {
  order: string[];
  offset: number;

  constructor(order: string[], offset: number) {
    this.order = order;
    this.offset = offset;
  }
}

/**
 * 拖动中的一步（照安卓 DragReorderColumn.onDrag）：被拖行 id 已累计偏移 offset（向下为正）；
 * 偏移超过邻行高度的一半就与邻行换位，并把偏移折算掉一个行高，让被拖行留在手指下。
 * 邻行不存在或不可拖（停用的方案不参与排序）时不换。
 */
export function dragStep(order: string[], id: string, offset: number, heights: Map<string, number>,
  canDrag: (id: string) => boolean): DragStep {
  const i = order.indexOf(id);
  if (i < 0) {
    return new DragStep(order, offset);
  }
  const j = offset > 0 ? i + 1 : i - 1;
  if (j < 0 || j >= order.length || !canDrag(order[j])) {
    return new DragStep(order, offset);
  }
  const h = heights.get(order[j]) ?? 0;
  if (Math.abs(offset) <= h / 2) {
    return new DragStep(order, offset);
  }
  const next = order.slice();
  next[i] = order[j];
  next[j] = order[i];
  return new DragStep(next, offset + (j > i ? -h : h));
}
