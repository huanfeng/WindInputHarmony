// 移植自安卓 app/src/test/.../keyboard/IconOverlayStampTest.kt（用例一一对应）
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { beforeEach, describe, expect, it } from 'vitest';
import { overlayStamp } from '../../../entry/src/main/ets/keyboard/IconSet';
import { NodeSkinFs } from '../_support/skinFs';

describe('IconOverlayStamp', () => {
  const nfs = new NodeSkinFs();
  let root = '';
  let icons = '';
  let dirs: string[] = [];

  beforeEach(() => {
    root = fs.mkdtempSync(path.join(os.tmpdir(), 'icons-'));
    icons = path.join(root, 'icons');
    fs.mkdirSync(icons, { recursive: true });
    dirs = [icons];
  });

  const svg = (name: string, body: string = '<svg/>'): string => {
    const f = path.join(icons, `${name}.svg`);
    fs.writeFileSync(f, body);
    return f;
  };
  const bump = (f: string): void => {
    const t = new Date(fs.statSync(f).mtimeMs + 2000);
    fs.utimesSync(f, t, t);
  };

  it('unchangedDirGivesSameStamp', () => {
    svg('a');
    expect(overlayStamp(dirs, nfs)).toEqual(overlayStamp(dirs, nfs));
  });

  it('rewrittenIconChangesStamp', () => {
    const f = svg('a');
    const before = overlayStamp(dirs, nfs);
    fs.writeFileSync(f, '<svg viewBox="0 0 24 24"/>');
    bump(f);
    expect(overlayStamp(dirs, nfs)).not.toEqual(before);
  });

  it('sameLengthNewerMtimeChangesStamp', () => {
    const f = svg('a', '<svg a/>');
    const before = overlayStamp(dirs, nfs);
    fs.writeFileSync(f, '<svg b/>');
    bump(f);
    expect(overlayStamp(dirs, nfs)).not.toEqual(before);
  });

  it('addedAndRemovedIconsChangeStamp', () => {
    svg('a');
    const one = overlayStamp(dirs, nfs);
    const b = svg('b');
    const two = overlayStamp(dirs, nfs);
    expect(two).not.toEqual(one);
    fs.rmSync(b);
    expect(overlayStamp(dirs, nfs)).toEqual(one);
  });

  it('nonSvgFilesAreIgnored', () => {
    svg('a');
    const before = overlayStamp(dirs, nfs);
    fs.writeFileSync(path.join(icons, 'README.md'), 'x');
    fs.writeFileSync(path.join(icons, 'a.svg.tmp'), 'x');
    expect(overlayStamp(dirs, nfs)).toEqual(before);
  });

  it('missingDirIsEmptyAndCreatingItCountsAsChange', () => {
    const later = path.join(root, 'later');
    const missing = overlayStamp([later], nfs);
    expect(missing).toEqual([[]]);
    fs.mkdirSync(later, { recursive: true });
    fs.writeFileSync(path.join(later, 'x.svg'), '<svg/>');
    expect(overlayStamp([later], nfs)).not.toEqual(missing);
  });
});
