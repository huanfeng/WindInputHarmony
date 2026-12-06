// 移植自安卓 app/src/test/.../panels/SymbolPagesTest.kt（用例一一对应）；
// 另补 SymbolPagesLoader 的缓存用例（安卓的 load 缓存没有单测，这里钉住文件戳语义）。
import { describe, expect, it } from 'vitest';
import { SymbolCategory, SymbolPages, SymbolPagesLoader } from '../../../entry/src/main/ets/panels/SymbolPages';
import { MemFile, readBundled } from '../_support/layoutFiles';
import { parseToml } from '../_support/toml';

describe('SymbolPages', () => {
  it('itemsSplitOnAnyWhitespaceAndKeepMultiCharSymbols', () => {
    const cats = SymbolPages.parse(parseToml(`
[[category]]
name = "中"
symbols = """
， 。  ……
—— ·
"""
`));
    expect(cats).toEqual([new SymbolCategory('中', ['，', '。', '……', '——', '·'])]);
  });

  it('missingCategoryTableMeansNoCategories', () => {
    expect(SymbolPages.parse(parseToml('x = 1'))).toEqual([]);
  });

  /** 随包数据：分类顺序按两家的底部 tab，名字不重，每类都有内容、类内无重复 */
  it('bundledDataIsWellFormed', () => {
    const cats = SymbolPages.parse(parseToml(readBundled('symbol_pages.toml')));
    expect(cats.slice(0, 8).map((c) => c.name)).toEqual(['中', '英', '括号', '货币', '数学', '序号', '拼音', '日文']);
    expect(new Set(cats.map((c) => c.name)).size).toBe(cats.length);
    for (const c of cats) {
      expect(c.items.length, `${c.name} 为空`).toBeGreaterThan(0);
      expect(new Set(c.items).size, `${c.name} 有重复`).toBe(c.items.length);
    }
  });

  it('ideographicSpaceIsNotASeparator', () => {
    // Java \s 不含全角空格，符号页里可能真有它当一项
    const cats = SymbolPages.parse(parseToml('[[category]]\nname = "x"\nsymbols = "a　b c"'));
    expect(cats[0].items).toEqual(['a　b', 'c']);
  });

  it('loaderCachesByFileStamp', () => {
    const f = new MemFile('symbol_pages.toml');
    f.write('[[category]]\nname = "a"\nsymbols = "1 2"');
    let reads = 0;
    const loader = new SymbolPagesLoader((rel) => (rel === 'symbol_pages.toml' && f.isFile() ? f : null),
      (t) => { reads++; return parseToml(t); });
    const first = loader.load();
    expect(loader.load()).toBe(first);
    expect(reads).toBe(1);
    f.write('[[category]]\nname = "b"\nsymbols = "1 2 3"');
    expect(loader.load()[0].name).toBe('b');
    f.delete();
    expect(loader.load()).toEqual([]);
  });

  it('loaderReturnsEmptyOnParseFailure', () => {
    const f = new MemFile('symbol_pages.toml');
    f.write('[[category]]\nsymbols = "1"');
    const logs: string[] = [];
    const loader = new SymbolPagesLoader(() => f, parseToml, (m) => logs.push(m));
    expect(loader.load()).toEqual([]);
    expect(logs.length).toBe(1);
  });
});
