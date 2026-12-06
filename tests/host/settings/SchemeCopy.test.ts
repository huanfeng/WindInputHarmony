// 移植自安卓 app/src/test/.../settings/SchemeCopyTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { parseToml } from '../_support/toml';
import { ConfigValue } from '../../../entry/src/main/ets/settings/ItemValues';
import {
  CopyTarget, copyBlocks, copySets, copyToTargets, schemeFamily,
} from '../../../entry/src/main/ets/settings/SchemeCopy';
import { SchemeFormData, SchemeFormIo, SchemeFormSet } from '../../../entry/src/main/ets/settings/SchemeFormValues';
import { SettingSource } from '../../../entry/src/main/ets/settings/SettingsManifest';
import { bundledManifest } from './_data';

const types = new Map([
  ['schema.pinyin.frequency.enabled', 'bool'],
  ['schema.pinyin.frequency.half_life', 'float'],
  ['schema.pinyin.shuangpin.allow_full_pinyin', 'bool'],
  ['schema.pinyin.separator', 'str'],
]);
const typeOf = (k: string) => types.get(k) ?? null;

class Io implements SchemeFormIo {
  applied = new Map<string, SchemeFormSet[]>();
  failOn: string | null = null;

  constructor(private effective: string) {}

  load(_id: string): SchemeFormData {
    return new SchemeFormData(parseToml(this.effective), {}, {}, []);
  }

  apply(id: string, sets: SchemeFormSet[], _resets: string[]): void {
    if (id === this.failOn) {
      throw new Error('坏文件');
    }
    this.applied.set(id, sets);
  }
}

describe('SchemeCopy', () => {
  it('pinyinAndShuangpinAreOneFamily', () => {
    expect(schemeFamily('pinyin')).toBe(schemeFamily('shuangpin'));
    expect(schemeFamily('codetable')).not.toBe(schemeFamily('pinyin'));
  });

  it('blocksSkipAuxCodeAndKeyboardOnlyItems', () => {
    const blocks = copyBlocks('pinyin', bundledManifest());
    const names = blocks.map((b) => b.name);
    expect(names, '辅助码按方案各配各的码表，不复制').not.toContain('辅助码');
    expect(names, '九宫格读法栏是键盘项，不按方案存').not.toContain('九宫格键盘');
    expect(names).toContain('调频');
    expect(blocks.flatMap((b) => b.items).every((it) => it.source === SettingSource.ENGINE)).toBe(true);
  });

  it('codetableBlocksIncludeSentenceTuning', () => {
    const sec = copyBlocks('codetable', bundledManifest()).find((b) => b.name === '整句输入（实验性）');
    const keys = (sec?.items ?? []).map((it) => it.key);
    expect(keys).toContain('schema.codetable.sentence_count');
  });

  it('shuangpinOnlyItemsAreNotWrittenToFullPinyin', () => {
    const items = copyBlocks('shuangpin', bundledManifest()).flatMap((b) => b.items);
    const eff = new Map<string, Object>([['schema.pinyin.shuangpin.allow_full_pinyin', true], ['schema.pinyin.separator', "'"]]);
    const toPinyin = copySets(items, eff, 'pinyin', typeOf).map((s) => s.key);
    expect(toPinyin).toEqual(['schema.pinyin.separator']);
    const toShuangpin = copySets(items, eff, 'shuangpin', typeOf).map((s) => s.key);
    expect(toShuangpin).toContain('schema.pinyin.shuangpin.allow_full_pinyin');
  });

  it('valuesKeepTheirCoreType', () => {
    const items = copyBlocks('pinyin', bundledManifest()).find((b) => b.name === '调频')!.items;
    const eff = new Map<string, Object>([['schema.pinyin.frequency.enabled', true], ['schema.pinyin.frequency.half_life', 30.0]]);
    const sets = new Map(copySets(items, eff, 'pinyin', typeOf).map((s) => [s.key, s.value]));
    expect(sets.get('schema.pinyin.frequency.enabled')).toEqual(ConfigValue.bool(true));
    expect(sets.get('schema.pinyin.frequency.half_life')).toEqual(ConfigValue.float(30.0));
  });

  it('copyWritesEveryTargetAndReportsFailures', () => {
    const io = new Io('"schema.pinyin.frequency.enabled" = true');
    io.failOn = 'bad';
    const items = copyBlocks('pinyin', bundledManifest()).find((b) => b.name === '调频')!.items;
    const r = copyToTargets('pinyin', items,
      [new CopyTarget('sp', '双拼', 'shuangpin'), new CopyTarget('bad', '坏方案', 'pinyin')], io, typeOf);
    expect(r.copied).toEqual(['双拼']);
    expect(r.failed.map((f) => f.name)).toEqual(['坏方案']);
    expect(io.applied.get('sp')!.map((s) => s.key)).toEqual(['schema.pinyin.frequency.enabled']);
  });
});
