// `<userRoot>/mobile/keymap.toml` 的读取缓存 + 合并入口（移植自安卓 KeymapRepository.kt）。
//
// 底层是设置里选的出厂预设（presetFile），其上是「自定义键位」页写的 editorFile，最上是用户手写的
// keymap.toml，逐手势依次覆盖。按（三个文件的存在、修改时间、长度）判断是否重读；文件不存在时是零开销的
// 空结果。解析告警只在每次重读时记一次日志，不重复刷。
// 平台差异：java.io.File 换成 DataFile，TOML 文本解析经注入的 parseToml。

import { KeyboardLayer, KeyDef } from '../KeyboardLayout';
import { DataFile, TomlParser } from '../LayoutRepository';
import { KeymapParseResult } from './Keymap';
import { KeymapMerge } from './KeymapMerge';
import { KeymapParser } from './KeymapParser';

export class KeymapRepository {
  private file: DataFile;
  private parseToml: TomlParser;
  private log: (msg: string) => void;
  private editorFile: DataFile | null;
  private presetFile: () => DataFile | null;

  private stamp: string = '';
  private parsed: KeymapParseResult = KeymapParseResult.empty();

  constructor(file: DataFile, parseToml: TomlParser, log?: (msg: string) => void,
    editorFile?: DataFile | null, presetFile?: () => DataFile | null) {
    this.file = file;
    this.parseToml = parseToml;
    this.log = log === undefined ? (_m: string): void => {} : log;
    this.editorFile = editorFile === undefined ? null : editorFile;
    this.presetFile = presetFile === undefined ? (): DataFile | null => null : presetFile;
  }

  /** 文件版本高于本版本支持（整份被忽略）；设置页据此提示 */
  get tooNew(): boolean {
    return this.current().tooNew;
  }

  private current(): KeymapParseResult {
    const preset = this.presetFile();
    const editor = this.editorFile;
    const now = [
      this.file.isFile(), this.file.lastModified(), this.file.length(),
      preset === null ? '' : preset.path, preset === null ? 0 : preset.lastModified(),
      preset === null ? 0 : preset.length(),
      editor !== null && editor.isFile(), editor === null ? 0 : editor.lastModified(),
      editor === null ? 0 : editor.length(),
    ].join('|');
    if (now === this.stamp) {
      return this.parsed;
    }
    const user = KeymapParser.load(this.file, this.parseToml);
    const base = preset === null ? KeymapParseResult.empty() : KeymapParser.load(preset, this.parseToml);
    const edited = editor === null ? KeymapParseResult.empty() : KeymapParser.load(editor, this.parseToml);
    const result = base.overlaid(edited).overlaid(user);
    for (const w of result.warnings) {
      this.log(w);
    }
    this.parsed = result;
    this.stamp = now;
    return this.parsed;
  }

  apply(rows: KeyDef[][], layer: KeyboardLayer): KeyDef[][] {
    return KeymapMerge.apply(rows, layer, this.current(), this.log);
  }
}
