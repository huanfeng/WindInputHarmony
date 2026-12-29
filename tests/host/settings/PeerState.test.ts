// 移植自安卓 app/src/test/.../settings/PeerStateTest.kt（用例一一对应；字符串资源 id 换成文案本身）
import { describe, expect, it } from 'vitest';
import {
  PeerState, PeerUsability, ShareResult, ShareResultKind,
} from '../../../entry/src/main/ets/settings/PeerState';

describe('PeerState', () => {
  it('stateAndUsable', () => {
    expect(PeerState.of(true, true)).toBe(PeerUsability.OK);
    expect(PeerState.of(false, true)).toBe(PeerUsability.NO_FILES);
    expect(PeerState.of(false, false)).toBe(PeerUsability.NEED_UPGRADE);
    expect(PeerState.of(true, false), '不兼容优先于没开文件互传').toBe(PeerUsability.NEED_UPGRADE);
    expect(PeerState.usable(true, true)).toBe(true);
    expect(PeerState.usable(false, true), 'files=false 不可选').toBe(false);
    expect(PeerState.usable(true, false), 'compat=false 不可选').toBe(false);
  });

  it('noteAndAllUnusableHint', () => {
    const NO_FILES = PeerUsability.NO_FILES;
    const NEED_UPGRADE = PeerUsability.NEED_UPGRADE;
    expect(PeerState.note(PeerUsability.OK)).toBeNull();
    expect(PeerState.note(NO_FILES)).toBe('未开文件互传');
    expect(PeerState.note(NEED_UPGRADE)).toBe('需升级');
    expect(PeerState.allUnusableHint([])).toBeNull();
    expect(PeerState.allUnusableHint([NO_FILES, PeerUsability.OK])).toBeNull();
    expect(PeerState.allUnusableHint([NO_FILES])).toBe('附近的设备都没有开启文件互传');
    expect(PeerState.allUnusableHint([NEED_UPGRADE, NO_FILES])).toBe('附近的设备都没有开启文件互传');
    expect(PeerState.allUnusableHint([NEED_UPGRADE, NEED_UPGRADE])).toBe('附近的设备版本需要升级');
  });

  it('everyShareResultMapsToItsOwnText', () => {
    const all = [
      ShareResult.of(ShareResultKind.Ok), ShareResult.of(ShareResultKind.NoPeer),
      ShareResult.of(ShareResultKind.Offline), ShareResult.tooLarge(1), ShareResult.tooLong(1),
      ShareResult.of(ShareResultKind.Disabled), ShareResult.of(ShareResultKind.FilesOff),
      ShareResult.of(ShareResultKind.PeerNoFiles), ShareResult.of(ShareResultKind.PeerIncompatible),
      ShareResult.of(ShareResultKind.NotRunning), ShareResult.of(ShareResultKind.Empty),
      ShareResult.of(ShareResultKind.Failed),
    ];
    const texts = all.map((r) => PeerState.resultText(r));
    expect(texts[0]).toBe('');
    expect(new Set(texts.slice(1)).size, '除 Ok 外每个值各有自己的文案').toBe(all.length - 1);
    expect(texts[3]).toBe('图片超过 1 MB 上限');
    expect(texts[4]).toBe('文字超过 1 KB，发不了');
    expect(PeerState.resultText(ShareResult.of(ShareResultKind.FilesOff))).toBe('文件互传已关闭，请在设置里打开');
    expect(PeerState.resultText(ShareResult.of(ShareResultKind.Disabled))).toBe('设备互联已关闭');
    expect(PeerState.resultText(ShareResult.of(ShareResultKind.PeerNoFiles))).toBe('对方未开启文件互传');
    expect(PeerState.resultText(ShareResult.of(ShareResultKind.PeerIncompatible))).toBe('对方版本不兼容，请升级清风输入法');
  });
});
