// 移植自安卓 app/src/test/.../keyboard/LayoutRepositoryTest.kt（用例一一对应）
// 安卓用临时目录里的真文件；这里用内存 MemFile 顶替，mtime / 长度的行为一一对应。
import { describe, expect, it } from 'vitest';
import { KeyAction, KeyboardLayer, KeyboardLayouts } from '../../../entry/src/main/ets/keyboard/KeyboardLayout';
import { LayoutRepository } from '../../../entry/src/main/ets/keyboard/LayoutRepository';
import { MemFile } from '../_support/layoutFiles';
import { parseToml } from '../_support/toml';

function setup(): { qwerty: MemFile; repo: LayoutRepository; writeRow: (chars: string) => void } {
  const qwerty = new MemFile('layouts/qwerty.toml');
  const repo = new LayoutRepository((rel) => (rel === 'layouts/qwerty.toml' && qwerty.isFile() ? qwerty : null),
    parseToml);
  const writeRow = (chars: string): void => {
    qwerty.write(`[[rows]]\nkey = [ { chars = "${chars}" } ]\n`);
  };
  return { qwerty, repo, writeRow };
}

describe('LayoutRepository', () => {
  it('parsedRowsAreCachedUntilTheFileChanges', () => {
    const { qwerty, repo, writeRow } = setup();
    writeRow('abc');
    const first = repo.rows(KeyboardLayer.LETTERS);
    expect(repo.rows(KeyboardLayer.LETTERS), '没改文件不该重新解析').toBe(first);
    writeRow('xyz');
    qwerty.modified = qwerty.modified + 2000;
    const second = repo.rows(KeyboardLayer.LETTERS);
    expect(second[0][0].action).toEqual(KeyAction.text('x'));
  });

  it('fileRewrittenWithinTheSameMtimeIsReparsedWhenLengthDiffers', () => {
    // 升级拷贝出厂数据时，预热线程可能读到拷贝中途的文件；写完 mtime 可能还是同一秒
    const { qwerty, repo, writeRow } = setup();
    writeRow('a');
    const stamp = qwerty.lastModified();
    expect(repo.rows(KeyboardLayer.LETTERS)[0][0].action).toEqual(KeyAction.text('a'));
    writeRow('xyz');
    qwerty.modified = stamp;
    expect(repo.rows(KeyboardLayer.LETTERS)[0][0].action).toEqual(KeyAction.text('x'));
  });

  it('missingFileFallsBackToBuiltin', () => {
    const { repo } = setup();
    expect(repo.rows(KeyboardLayer.NUMBER)).toEqual(KeyboardLayouts.rows(KeyboardLayer.NUMBER));
  });
});
