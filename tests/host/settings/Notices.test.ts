// 移植自安卓 app/src/test/.../settings/NoticesTest.kt（用例一一对应）
// 数据目录从安卓的 src/main/assets 换成鸿蒙的 rawfile（内容同步自安卓）
import { existsSync, readFileSync, statSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import { parseToml } from '../_support/toml';
import {
  FULL_TEXTS, NOTICES_DIR, NO_TEXT, Notice, groupNotices, parseNotices, rustCratesDisplayText,
} from '../../../entry/src/main/ets/settings/LicensesSection';
import { RAWFILE } from './_data';

const dir = resolve(RAWFILE, NOTICES_DIR);
const isFile = (p: string) => existsSync(p) && statSync(p).isFile();
const notices = (): Notice[] => parseNotices(parseToml(readFileSync(resolve(dir, 'notices.toml'), 'utf8')));

describe('Notices', () => {
  // 点开许可证要能看到全文：声明里写的 id 若有全文，文件必须在
  it('everyFullTextLicenseFileExists', () => {
    for (const id of FULL_TEXTS) {
      expect(isFile(resolve(dir, `${id}.txt`)), `缺少许可证全文 ${id}.txt`).toBe(true);
    }
    const unknown = notices().map((n) => n.license).filter((l) => !FULL_TEXTS.has(l) && !NO_TEXT.has(l));
    expect(unknown, '没有全文的许可证').toEqual([]);
  });

  // 随包数据都要有声明：rawfile/data 下的词库与数据目录在这里各对上一条。
  // 往 rawfile 加了新数据却忘了写声明，这条会挂。
  it('bundledDataHasNotices', () => {
    const names = notices().map((n) => n.name + n.usage).join(' ');
    // 列表而非 map：一份数据可以有几个来源，各要一条声明
    const required: Array<[string, string]> = [
      ['schemas/wubi86', 'rime-wubi86-jidian'],
      ['schemas/wubi86/wubi86_chaizi.txt', 'wubi86_chaizi.txt'],
      ['schemas/wubi86/HeiTiZiGen.ttf', 'HeiTiZiGen.ttf'],
      ['schemas/pinyin', 'rime-frost'],
      ['schemas/english', 'rime-frost'],
      ['schemas/english/en_freq.txt', 'google-10000-english'],
      ['opencc', 'OpenCC'],
      ['emoji', 'rime-emoji'],
      ['pinyin_map.txt', 'pinyin-data'],
      ['charsets/common_han.yaml', '通用规范汉字表'],
      ['charsets/emoji.yaml', 'Unicode emoji-data'],
      ['assoc/assoc_bigram.txt', 'rime-octagram-data'],
      ['assoc/assoc_bigram.txt', '中文维基百科'],
      ['schemas/pinyin/grammar/wanxiang-mini.gram', '万象拼音语法模型（rime-wanxiang-data）'],
    ];
    const data = resolve(RAWFILE, 'data');
    for (const [path, notice] of required) {
      expect(existsSync(resolve(data, path)), `测试清单过期：${path} 已不在 rawfile/data`).toBe(true);
      expect(names.includes(notice), `${path} 缺少「${notice}」的声明`).toBe(true);
    }
  });

  // 以 AND 连接的许可证是「都得遵守」，不能挑一个：这类许可证必须有全文随包
  // （例：unicode-ident 是 (MIT OR Apache-2.0) AND Unicode-3.0）。
  it('rustAndLicensesHaveFullTexts', () => {
    const required = new Set<string>();
    for (const line of readFileSync(resolve(dir, 'rust-crates.txt'), 'utf8').split('\n')) {
      if (line.startsWith('#')) {
        continue;
      }
      const tab = line.indexOf('\t');
      if (tab < 0) {
        continue;
      }
      const lic = line.substring(tab + 1);
      const and = lic.indexOf(' AND ');
      const tail = and < 0 ? '' : lic.substring(and + 5).trim();
      if (tail.length > 0) {
        required.add(tail);
      }
    }
    const missing = [...required].filter((it) => !FULL_TEXTS.has(it) || !isFile(resolve(dir, `${it}.txt`)));
    expect(missing, 'AND 许可证缺全文').toEqual([]);
  });

  it('rustCrateListIsGenerated', () => {
    const lines = readFileSync(resolve(dir, 'rust-crates.txt'), 'utf8').split('\n')
      .filter((l) => !l.startsWith('#') && l.trim().length > 0);
    expect(lines.length, 'Rust 依赖清单为空，跑 scripts/gen-rust-licenses.sh').toBeGreaterThan(20);
    expect(lines.every((l) => !l.startsWith('wind-')), '清单里不该有 wind-* 自家 crate').toBe(true);
  });

  // 鸿蒙侧新增：分组保持清单顺序、依赖清单展示文本去注释
  it('groupingAndDisplayText', () => {
    const groups = groupNotices(notices());
    expect(groups[0].group).toBe('核心');
    expect(groups.map((g) => g.items.length).reduce((a, b) => a + b, 0)).toBe(notices().length);
    expect(rustCratesDisplayText('# c\nfoo\tMIT\n\nbar\tISC\n')).toBe('foo MIT\nbar ISC');
  });
});
