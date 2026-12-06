// 移植自安卓 app/src/test/.../settings/SchemaListTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { InstalledSchemaInfo } from '../../../entry/src/main/ets/settings/SchemaDetailSection';
import {
  schemaHomeSummary, schemaRowSummary, schemeIdOf, schemeSub,
} from '../../../entry/src/main/ets/settings/SettingsActivity';

const s = (id: string, locked = false, enabled = true) => new InstalledSchemaInfo(id, id, enabled, locked, false, true);

describe('SchemaList', () => {
  it('rowSummary', () => {
    expect(schemaRowSummary(s('pinyin'), 'pinyin')).toBe('正在使用');
    expect(schemaRowSummary(s('english', true), 'pinyin')).toBe('中英键切换要用，不能关');
    expect(schemaRowSummary(s('english', true), 'english')).toBe('正在使用 · 中英键切换要用，不能关');
    expect(schemaRowSummary(s('wubi86'), 'pinyin')).toBeNull();
  });

  it('homeSummary', () => {
    expect(schemaHomeSummary('全拼', 3)).toBe('正在使用：全拼 · 已启用 3 个');
    expect(schemaHomeSummary(null, 3)).toBe('已启用 3 个');
  });

  it('schemeRouteRoundTrip', () => {
    expect(schemeIdOf(schemeSub('pinyin'))).toBe('pinyin');
    expect(schemeIdOf('模糊音')).toBeNull();
  });
});
