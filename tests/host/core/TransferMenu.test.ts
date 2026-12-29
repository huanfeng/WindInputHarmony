// 移植自安卓 app/src/test/.../core/TransferMenuTest.kt（用例一一对应）
// 接收页：清空记录的判定与逐条操作的可用性。
// 未移植：folderOnlyPlanHasNoFileStep（测的是安卓 ReceiveOpen 打开目录的回退链，鸿蒙没有这些系统入口）
import { describe, expect, it } from 'vitest';
import { TransferBoard, TransferState } from '../../../entry/src/main/ets/core/TransferBoard';
import {
  TransferAction, TransferFileKind, TransferGroup, TransferMenu,
} from '../../../entry/src/main/ets/core/TransferMenu';

function board(): TransferBoard {
  const b = new TransferBoard();
  b.onPending('p', '书房', 'p.zip', 1, 9000000, false, 0);
  b.onSent('s', 's.txt', 1, '书房', 0);
  b.onState('d', TransferState.DONE, '', 'd.png', 5, '书房', false, 0);
  b.onState('f', TransferState.FAILED, '断了', 'f.png', 5, '书房', false, 0);
  b.onState('o', TransferState.DONE, '', 'o.png', 5, '书房', true, 0);
  return b;
}

describe('TransferMenu', () => {
  it('clearDisabledWithoutEnded', () => {
    const b = new TransferBoard();
    b.onPending('p', '书房', 'p.zip', 1, 9000000, false, 0);
    expect(TransferMenu.canClear(b.items())).toBe(false);
    expect(TransferMenu.canClear([])).toBe(false);
    expect(TransferMenu.canClear(board().items())).toBe(true);
  });

  // 清空只清已结束的；进行中与待确认的保留
  it('clearEndedKeepsLive', () => {
    const b = board();
    expect(b.clearEnded()).toEqual(3);
    expect(new Set(b.items().map((i) => i.id))).toEqual(new Set(['p', 's']));
    expect(b.hasEnded()).toBe(false);
    expect(b.clearEnded()).toEqual(0);
  });

  it('openOnlyForReceivedDone', () => {
    const b = board();
    expect(TransferMenu.canOpenFolder(b.get('d')!)).toBe(true);
    expect(TransferMenu.canOpenFolder(b.get('f')!)).toBe(false);
    expect(TransferMenu.canOpenFolder(b.get('o')!)).toBe(false);
    expect(TransferMenu.canOpenFolder(b.get('p')!)).toBe(false);
  });

  it('openFileNeedsUri', () => {
    const b = board();
    expect(TransferMenu.canOpenFile(b.get('d')!)).toBe(false);
    expect(b.setOpen('d', 'content://x/1', 'image/png')).toBe(true);
    expect(TransferMenu.canOpenFile(b.get('d')!)).toBe(true);
    // 之后的迟到状态不抹掉 URI
    b.onState('d', TransferState.CANCELLED, '', 'd.png', 5, '书房', false, 1);
    expect(b.get('d')!.openUri).toEqual('content://x/1');
  });

  // 分组：待本机确认的、进行中的（含等对方接收）、已结束的；空组不出
  it('groupsByState', () => {
    const g = TransferMenu.groups(board().items());
    expect(g.map((i) => i.group)).toEqual([TransferGroup.AWAITING, TransferGroup.LIVE, TransferGroup.RECENT]);
    expect(g[0].items.map((i) => i.id)).toEqual(['p']);
    expect(g[1].items.map((i) => i.id)).toEqual(['s']);
    expect(new Set(g[2].items.map((i) => i.id))).toEqual(new Set(['d', 'f', 'o']));
    expect(TransferMenu.groups([])).toEqual([]);
    const onlyEnded = new TransferBoard();
    onlyEnded.onState('d', TransferState.DONE, '', 'd.png', 5, '书房', false, 0);
    expect(TransferMenu.groups(onlyEnded.items()).map((i) => i.group)).toEqual([TransferGroup.RECENT]);
  });

  it('subtitlePerState', () => {
    const b = board();
    const label = (s: TransferState): string => TransferState[s];
    expect(TransferMenu.subtitle(b.get('p')!, 0, '书房', label)).toEqual('来自 书房 · 1 B · 9000 秒后过期');
    expect(TransferMenu.subtitle(b.get('s')!, 0, '书房', label)).toEqual('发给 书房 · 1 B · 等待对方接收');
    expect(TransferMenu.subtitle(b.get('d')!, 0, '书房', label)).toEqual('来自 书房 · 5 B · DONE');
    expect(TransferMenu.subtitle(b.get('f')!, 0, '书房', label)).toEqual('来自 书房 · 5 B · FAILED：断了');
    expect(TransferMenu.subtitle(b.get('o')!, 0, '书房', label)).toEqual('发给 书房 · 5 B · DONE');
    b.onProgress('s', 2048, 4096, 0);
    expect(TransferMenu.subtitle(b.get('s')!, 0, '书房', label)).toEqual('发给 书房 · 4 KB · 50%');
  });

  // 已结束的才有菜单；打开文件要有 URI，所在文件夹只给收到的；复制文件名都有
  it('endedActions', () => {
    const b = board();
    expect(TransferMenu.actions(b.get('p')!)).toEqual([]);
    expect(TransferMenu.actions(b.get('s')!)).toEqual([]);
    expect(TransferMenu.actions(b.get('d')!)).toEqual([TransferAction.OPEN_FOLDER, TransferAction.COPY_NAME]);
    b.setOpen('d', 'content://x/1', 'image/png');
    expect(TransferMenu.actions(b.get('d')!)).toEqual([
      TransferAction.OPEN_FILE, TransferAction.OPEN_FOLDER, TransferAction.COPY_NAME,
    ]);
    expect(TransferMenu.actions(b.get('f')!)).toEqual([TransferAction.COPY_NAME]);
    expect(TransferMenu.actions(b.get('o')!)).toEqual([TransferAction.COPY_NAME]);
  });

  it('kindByExtension', () => {
    expect(TransferMenu.kindOf('a.JPG')).toEqual(TransferFileKind.IMAGE);
    expect(TransferMenu.kindOf('a.b.mp3')).toEqual(TransferFileKind.AUDIO);
    expect(TransferMenu.kindOf('clip.mp4')).toEqual(TransferFileKind.VIDEO);
    expect(TransferMenu.kindOf('报告.pdf')).toEqual(TransferFileKind.DOC);
    expect(TransferMenu.kindOf('setup.exe')).toEqual(TransferFileKind.OTHER);
    expect(TransferMenu.kindOf('README')).toEqual(TransferFileKind.OTHER);
    expect(TransferMenu.kindOf('archive.')).toEqual(TransferFileKind.OTHER);
  });
});
