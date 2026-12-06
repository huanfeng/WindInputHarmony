// 移植自安卓 app/src/test/.../settings/SchemeImportStateTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { SchemeImportPreview, SchemePreviewInfo } from '../../../entry/src/main/ets/settings/SchemeImport';

function preview(o: { conflicts?: string[]; overridesBuiltin?: string[]; overridesFiles?: string[]; replace?: boolean } = {}):
  SchemeImportPreview {
  return new SchemeImportPreview('x', new SchemePreviewInfo(
    '', '', ['pinyin'], [], o.conflicts ?? [], [], [], o.overridesBuiltin ?? [], o.overridesFiles ?? [], false,
  ), o.replace ?? false);
}

describe('SchemeImportState', () => {
  it('plainImportNeedsNoConfirm', () => {
    expect(preview().needsConfirm).toBe(false);
  });

  it('overridingBuiltinSchemaNeedsConfirm', () => {
    const p = preview({ overridesBuiltin: ['pinyin'] });
    expect(p.effectiveOverrideSchemas).toEqual(['pinyin']);
    expect(p.needsConfirm).toBe(true);
  });

  it('shadowingBuiltinResourceNeedsConfirm', () => {
    expect(preview({ overridesFiles: ['pinyin/rime_frost.dict.yaml'] }).needsConfirm).toBe(true);
  });

  // 用户层已有同名文件且这次 Merge 会跳过：不会真的遮住自带，不提示也不二次确认
  it('skippedConflictsDoNotCountAsOverride', () => {
    const p = preview({
      conflicts: ['pinyin.schema.toml', 'pinyin/a.dict.yaml'],
      overridesBuiltin: ['pinyin'],
      overridesFiles: ['pinyin/a.dict.yaml'],
    });
    expect(p.effectiveOverrideSchemas).toEqual([]);
    expect(p.effectiveOverrideFiles).toEqual([]);
    expect(p.needsConfirm).toBe(false);
    // 打开「覆盖」后才算
    const r = p.withReplace(true);
    expect(r.effectiveOverrideSchemas).toEqual(['pinyin']);
    expect(r.needsConfirm).toBe(true);
  });

  it('replacingUserFilesNeedsConfirm', () => {
    expect(preview({ conflicts: ['my.schema.toml'], replace: true }).needsConfirm).toBe(true);
    expect(preview({ conflicts: ['my.schema.toml'], replace: false }).needsConfirm).toBe(false);
  });
});
