import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { DATA_GROUP_ID } from '../../../entry/src/main/ets/ipc/RpcMethods';
import { clipAccessSummary, shouldOpenSetting } from '../../../entry/src/main/ets/settings/ClipAccess';

const root = join(__dirname, '../../..');

describe('ClipAccess', () => {
  it('summaryFollowsGrant', () => {
    expect(clipAccessSummary(true)).toContain('已允许');
    expect(clipAccessSummary(false)).toContain('未允许');
  });

  it('opensSettingOnlyWhenDialogWasSuppressed', () => {
    expect(shouldOpenSetting(false, false)).toBe(true);
    expect(shouldOpenSetting(false, true)).toBe(false);
    expect(shouldOpenSetting(true, false)).toBe(false);
  });

  // 三处的组号必须一致，否则 getGroupDir 取不到共享目录
  it('dataGroupIdMatchesModuleAndDebugProfile', () => {
    const mod = readFileSync(join(root, 'entry/src/main/module.json5'), 'utf8');
    expect(mod).toContain(`"dataGroupIds": ["${DATA_GROUP_ID}"]`);
    expect(readFileSync(join(root, 'scripts/sign-debug.sh'), 'utf8')).toContain(`['${DATA_GROUP_ID}']`);
  });
});
