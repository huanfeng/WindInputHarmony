// 移植自安卓 app/src/test/.../keyboard/keymap/KeymapPresetsTest.kt
// 安卓的临时目录真文件换成内存 MemFile；statusTextOnlyWhenSomethingToSay 的 keymapStatusText 在设置区 SettingsScreens。
import { describe, expect, it } from 'vitest';
import { KeyboardLayer, KeyboardLayouts, KeyDef } from '../../../../entry/src/main/ets/keyboard/KeyboardLayout';
import { Gesture, KeyOutput } from '../../../../entry/src/main/ets/keyboard/keymap/Keymap';
import { KeymapMerge } from '../../../../entry/src/main/ets/keyboard/keymap/KeymapMerge';
import { KeymapParser } from '../../../../entry/src/main/ets/keyboard/keymap/KeymapParser';
import { KeymapPresets } from '../../../../entry/src/main/ets/keyboard/keymap/KeymapPresets';
import { KeymapRepository } from '../../../../entry/src/main/ets/keyboard/keymap/KeymapRepository';
import { MemFile, readBundled } from '../../_support/layoutFiles';
import { parseToml } from '../../_support/toml';
import { keymapStatusText } from '../../../../entry/src/main/ets/settings/SettingsScreens';

/** 把随包预设读进内存文件（对应安卓的 presetFile(id)） */
function presetFile(id: string): MemFile {
  const rel = KeymapPresets.fileFor(id) as string;
  const f = new MemFile(rel);
  f.write(readBundled(rel), 1);
  return f;
}

const parse = (text: string) => KeymapParser.parseText(text, parseToml);

function swipeOf(r: KeyDef[][], id: string): string | null {
  return (r.flat().find((k) => k.id === id) as KeyDef).swipeUp;
}

describe('KeymapPresets', () => {
  it('everyPresetParsesCleanlyAndHitsRealKeys', () => {
    for (const id of KeymapPresets.IDS) {
      const f = presetFile(id);
      expect(f.isFile(), `${id} 文件存在`).toBe(true);
      const r = KeymapParser.load(f, parseToml);
      expect(r.warnings, `${id} 无警告：${r.warnings}`).toEqual([]);
      expect(r.tooNew).toBe(false);
      // 合并到真实布局时每个键位 id 都找得到、没有被告警跳过
      const warns: string[] = [];
      KeymapMerge.apply(KeyboardLayouts.qwerty, KeyboardLayer.LETTERS, r, (m) => warns.push(m));
      expect(warns, `${id} 合并告警：${warns}`).toEqual([]);
    }
  });

  it('unknownPresetIdMeansNoPreset', () => {
    expect(KeymapPresets.fileFor(KeymapPresets.DEFAULT)).toBeNull();
    expect(KeymapPresets.fileFor('nope')).toBeNull();
  });

  it('userOverridesWinPerGestureOverPreset', () => {
    const preset = parse(`
[layer.letters.key.z]
swipe_up = "《"
swipe_down = { func = "undo" }
[layer.letters.key.x]
swipe_up = "》"
`);
    const user = parse('[layer.letters.key.z]\nswipe_up = "〔"');
    const m = preset.overlaid(user);
    // 用户改了 z 的上滑，预设的 z 下滑与 x 上滑保留
    expect(m.overrideFor('letters', 'z', Gesture.SWIPE_UP)?.output).toEqual(KeyOutput.text('〔'));
    expect(m.overrideFor('letters', 'z', Gesture.SWIPE_DOWN)?.output).toEqual(KeyOutput.func('undo'));
    expect(m.overrideFor('letters', 'x', Gesture.SWIPE_UP)?.output).toEqual(KeyOutput.text('》'));
  });

  it('repositoryAppliesPresetThenUserFile', () => {
    const user = new MemFile('keymap.toml');
    const preset = presetFile('cn_marks');
    const repo = new KeymapRepository(user, parseToml, undefined, null, () => preset);
    const rows = KeyboardLayouts.qwerty;
    expect(swipeOf(repo.apply(rows, KeyboardLayer.LETTERS), 'z')).toBe('《');
    user.write('[layer.letters.key.z]\nswipe_up = "（"');
    // 修改时间可能同秒：靠长度变化也会重读
    expect(swipeOf(repo.apply(rows, KeyboardLayer.LETTERS), 'z')).toBe('（');
    expect(swipeOf(repo.apply(rows, KeyboardLayer.LETTERS), 'x')).toBe('》');
    user.delete();
    expect(swipeOf(repo.apply(rows, KeyboardLayer.LETTERS), 'z')).toBe('《');
  });

  it('editorFileSitsBetweenPresetAndHandWrittenFile', () => {
    const user = new MemFile('keymap.toml');
    const editor = new MemFile('keymap_editor.toml');
    const preset = presetFile('cn_marks');
    const repo = new KeymapRepository(user, parseToml, undefined, editor, () => preset);
    const rows = KeyboardLayouts.qwerty;
    const swipe = (id: string): string | null => swipeOf(repo.apply(rows, KeyboardLayer.LETTERS), id);
    expect(swipe('z')).toBe('《'); // 只有预设
    editor.write('[layer.letters.key.z]\nswipe_up = "（"');
    expect(swipe('z')).toBe('（'); // 页面的改动盖过预设
    expect(swipe('x')).toBe('》'); // 预设里页面没动的键保留
    user.write('[layer.letters.key.z]\nswipe_up = "〔"');
    expect(swipe('z')).toBe('〔'); // 手写文件最优先
    user.delete();
    expect(swipe('z')).toBe('（');
  });

  it('noPresetAndNoFileLeavesLayoutUntouched', () => {
    const repo = new KeymapRepository(new MemFile('none.toml'), parseToml);
    expect(repo.apply(KeyboardLayouts.qwerty, KeyboardLayer.LETTERS)).toBe(KeyboardLayouts.qwerty);
  });

  it('tooNewUserFileKeepsPresetButFlagsNotice', () => {
    const user = new MemFile('keymap.toml');
    user.write('version = 9\n[layer.letters.key.z]\nswipe_up = "x"');
    const preset = presetFile('cn_marks');
    const repo = new KeymapRepository(user, parseToml, undefined, null, () => preset);
    expect(repo.tooNew).toBe(true);
    const z = repo.apply(KeyboardLayouts.qwerty, KeyboardLayer.LETTERS).flat().find((k) => k.id === 'z') as KeyDef;
    expect(z.swipeUp).toBe('《'); // 用户文件整份忽略，预设照常
  });

  it('statusTextOnlyWhenSomethingToSay', () => {
    expect(keymapStatusText(false, 1, 0)).toBeNull();
    expect(keymapStatusText(true, 3, 0)!.includes('更新版本')).toBe(true);
    expect(keymapStatusText(false, 1, 2)!.includes('2 处')).toBe(true);
  });
});
