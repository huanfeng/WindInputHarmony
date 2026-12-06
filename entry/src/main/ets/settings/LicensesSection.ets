// 开源许可页的数据解析（移植自安卓 settings/LicensesSection.kt 的 Notice / Notices）。
//
// 随包分发的词库数据与程序库逐条列出（名称、用途、许可证、来源），点开许可证看全文。拼音词库是 GPL-3.0，
// 原文分发并附带许可证全文是分发条件。notices.toml 在 rawfile/licenses/，格式见其头部注释；
// 读 rawfile、tomlToJson 转 TomlTable、渲染列表与全文都留给 UI 层。

import { TomlTable, tomlString, tomlTableArray } from '../common/Toml';

/** 一条第三方声明 */
export class Notice {
  group: string;
  name: string;
  usage: string;
  license: string;
  url: string;

  constructor(group: string, name: string, usage: string, license: string, url: string) {
    this.group = group;
    this.name = name;
    this.usage = usage;
    this.license = license;
    this.url = url;
  }
}

/** 一组声明（同 group 的条目，组按首次出现顺序） */
export class NoticeGroup {
  group: string;
  items: Notice[];

  constructor(group: string, items: Notice[]) {
    this.group = group;
    this.items = items;
  }
}

/** rawfile 下的目录：notices.toml、各许可证全文（<id>.txt）、Rust 依赖清单 */
export const NOTICES_DIR: string = 'licenses';

/** 有全文的许可证 id（= NOTICES_DIR 下的文件名去掉 .txt） */
export const FULL_TEXTS: Set<string> = new Set<string>([
  'GPL-3.0', 'LGPL-3.0', 'Apache-2.0', 'MIT', 'MPL-2.0', 'ISC', 'Unicode-3.0', 'CC-BY-SA-4.0', 'CC-BY-4.0',
  'BSD-3-Clause',
]);

/** 没有许可证文本可附的来源：政府发布的公开标准；来源未附任何许可的数据（拆字库、字根字体，同电脑版 NOTICE） */
export const NO_TEXT: Set<string> = new Set<string>(['公开标准', '未声明']);

/** 解析 notices.toml（已转成 TomlTable）；缺 name / license 抛错 */
export function parseNotices(root: TomlTable): Notice[] {
  const arr = tomlTableArray(root, 'notice');
  const out: Notice[] = [];
  if (arr === null) {
    return out;
  }
  for (const t of arr) {
    const name = tomlString(t, 'name');
    if (name === null) {
      throw new Error('notice 缺少 name');
    }
    const license = tomlString(t, 'license');
    if (license === null) {
      throw new Error(name + ' 缺少 license');
    }
    out.push(new Notice(tomlString(t, 'group') ?? '', name, tomlString(t, 'usage') ?? '', license,
      tomlString(t, 'url') ?? ''));
  }
  return out;
}

/** 按 group 分组，组与组内都保持清单顺序 */
export function groupNotices(notices: Notice[]): NoticeGroup[] {
  const map = new Map<string, Notice[]>();
  for (const n of notices) {
    const list = map.get(n.group);
    if (list === undefined) {
      map.set(n.group, [n]);
    } else {
      list.push(n);
    }
  }
  const out: NoticeGroup[] = [];
  map.forEach((items: Notice[], group: string) => {
    out.push(new NoticeGroup(group, items));
  });
  return out;
}

/** Rust 依赖清单（rust-crates.txt）展示用文本：去掉注释行与空行，制表符换成空格 */
export function rustCratesDisplayText(raw: string): string {
  return raw.split('\n')
    .filter((l: string) => !l.startsWith('#') && l.trim().length > 0)
    .map((l: string) => l.split('\t').join(' '))
    .join('\n');
}
