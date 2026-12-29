// 移植自安卓 app/src/test/.../core/NotifyGateTest.kt
// 鸿蒙只有「是否允许通知」一项、不分系统版本，未移植：noPermissionBelow13_stillAllowed（按安卓版本区分）、
// appNotificationsOff_notAllowed（与 noPermissionOn13Plus_notAllowed 是同一个输入）
import { describe, expect, it } from 'vitest';
import { NotifyGate } from '../../../entry/src/main/ets/core/NotifyGate';
import { FILES_DESC, FILES_INFO, FILES_NOTIFY_OFF } from '../../../entry/src/main/ets/settings/sync/ClipSyncModel';

/** 系统 SlotLevel.LEVEL_DEFAULT */
const LEVEL_DEFAULT = 3;

describe('NotifyGate', () => {
  it('grantedAndEnabled_allowed', () => {
    expect(NotifyGate.allowed(true)).toBe(true);
  });

  it('noPermissionOn13Plus_notAllowed', () => {
    expect(NotifyGate.allowed(false)).toBe(false);
    expect(NotifyGate.allowed(false, LEVEL_DEFAULT)).toBe(false);
  });

  it('channelBlocked_notAllowed', () => {
    expect(NotifyGate.allowed(true, NotifyGate.LEVEL_NONE)).toBe(false);
    expect(NotifyGate.allowed(true, LEVEL_DEFAULT)).toBe(true);
    expect(NotifyGate.allowed(true, null)).toBe(true);
  });

  it('askPermissionOnlyOn13PlusWhenMissing', () => {
    expect(NotifyGate.shouldAskPermission(false)).toBe(true);
    expect(NotifyGate.shouldAskPermission(true)).toBe(false);
  });

  it('filesInfoKeepsBackgroundAdviceInInfoNotSummary', () => {
    // 鸿蒙没有允许后台运行的说法，ⓘ 里写的是收发时机
    expect(FILES_INFO).toContain('键盘弹出');
    expect(FILES_DESC).not.toContain('后台');
    expect(FILES_DESC.length).toBeLessThanOrEqual(20);
    expect(FILES_NOTIFY_OFF.length).toBeLessThanOrEqual(20);
  });
});
