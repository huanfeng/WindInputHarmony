// 分类符号页数据（移植自安卓 panels/SymbolPages.kt）：`data/symbol_pages.toml`，格式见该文件头部注释。
// 解析是纯函数；用户层 > 出厂层的文件解析与「文件戳不变就不重解析」的缓存由 SymbolPagesLoader 承担
// （文件系统与 TOML 文本解析都经注入，host 上用内存实现测）。

import { TomlTable } from '../common/Toml';
import { DataFile, TomlParser } from '../keyboard/LayoutRepository';
import { strictArray, strictString, strictTableAt } from '../keyboard/TomlStrict';

/** 分类符号页的一个分类（底部 tab 一格） */
export class SymbolCategory {
  readonly name: string;
  readonly items: string[];

  constructor(name: string, items: string[]) {
    this.name = name;
    this.items = items;
  }
}

/** Java `\s`（不带 UNICODE_CHARACTER_CLASS）只含这六个 ASCII 空白；JS 的 \s 还会吞全角空格 / NBSP，不能用 */
const WHITESPACE_RUN: RegExp = /[ \t\n\x0B\f\r]+/;

export class SymbolPages {
  static readonly FILE: string = 'symbol_pages.toml';

  static parse(toml: TomlTable): SymbolCategory[] {
    const array = strictArray(toml, 'category');
    if (array === null) {
      return [];
    }
    const out: SymbolCategory[] = [];
    for (let i = 0; i < array.length; i++) {
      const t = strictTableAt(array, i);
      const name = strictString(t, 'name');
      if (name === null) {
        throw new Error(`category[${i}] 缺少 name`);
      }
      const symbols = strictString(t, 'symbols');
      const items = (symbols === null ? '' : symbols).split(WHITESPACE_RUN)
        .filter((s: string): boolean => s.length !== 0);
      out.push(new SymbolCategory(name, items));
    }
    return out;
  }
}

/**
 * 符号页加载 + 缓存：用户层 > 出厂层（resolve 负责）；都读不出来时返回空表（页面只剩「最近」，不至于崩）。
 * 结果按文件（路径 + 修改时间 + 长度）缓存：每次弹键盘都会新建符号页，没必要每次读盘解析。
 */
export class SymbolPagesLoader {
  private resolve: (rel: string) => DataFile | null;
  private parseToml: TomlParser;
  private log: (msg: string) => void;
  private cached: string | null = null;
  private cachedPages: SymbolCategory[] = [];

  constructor(resolve: (rel: string) => DataFile | null, parseToml: TomlParser, log?: (msg: string) => void) {
    this.resolve = resolve;
    this.parseToml = parseToml;
    this.log = log === undefined ? (_m: string): void => {} : log;
  }

  load(): SymbolCategory[] {
    const file = this.resolve(SymbolPages.FILE);
    if (file === null) {
      return [];
    }
    const key = `${file.path}|${file.lastModified()}|${file.length()}`;
    if (key === this.cached) {
      return this.cachedPages;
    }
    try {
      const pages = SymbolPages.parse(this.parseToml(file.readText()));
      this.cached = key;
      this.cachedPages = pages;
      return pages;
    } catch (e) {
      this.log(`${SymbolPages.FILE} parse failed: ${e}`);
      return [];
    }
  }
}
