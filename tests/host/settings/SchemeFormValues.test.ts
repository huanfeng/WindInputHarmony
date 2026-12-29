// 移植自安卓 app/src/test/.../settings/SchemeFormValuesTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { parseToml } from '../_support/toml';
import { ConfigValue, ConfigValueKind, ItemValues } from '../../../entry/src/main/ets/settings/ItemValues';
import {
  SchemeFormData, SchemeFormIo, SchemeFormSet, SchemeFormValues,
} from '../../../entry/src/main/ets/settings/SchemeFormValues';
import { SettingItem, SettingSource, SettingOption } from '../../../entry/src/main/ets/settings/SettingsManifest';

function toml(m: Map<string, string>): ReturnType<typeof parseToml> {
  return parseToml([...m.entries()].map(([k, v]) => `"${k}" = ${v}`).join('\n'));
}

/** 假的核心：记下每次写入，写后按 sets / resets 改 effective */
class FakeIo implements SchemeFormIo {
  eff: Map<string, string>;
  calls: Array<[SchemeFormSet[], string[]]> = [];

  constructor(effective: Map<string, string>, private defaults: Map<string, string>) {
    this.eff = new Map(effective);
  }

  load(_id: string): SchemeFormData {
    return new SchemeFormData(toml(this.eff), toml(this.defaults),
      parseToml('"schema.pinyin.english_merge.exact_position" = 1\n'), []);
  }

  apply(_id: string, sets: SchemeFormSet[], resets: string[]): void {
    this.calls.push([sets, resets]);
    for (const s of sets) {
      const v = s.value;
      switch (v.kind) {
        case ConfigValueKind.BOOL: this.eff.set(s.key, String(v.b)); break;
        case ConfigValueKind.INT: this.eff.set(s.key, String(v.i)); break;
        case ConfigValueKind.STR: this.eff.set(s.key, `"${v.s}"`); break;
        case ConfigValueKind.FLOAT: this.eff.set(s.key, String(v.f)); break;
        default: throw new Error('unexpected');
      }
    }
    for (const k of resets) {
      this.eff.set(k, this.defaults.get(k)!);
    }
  }
}

const types = new Map<string, string>([
  ['schema.pinyin.frequency.enabled', 'bool'],
  ['schema.pinyin.sentence_count', 'int'],
  ['schema.pinyin.separator', 'enum'],
  ['schema.pinyin.frequency.half_life', 'float'],
]);

function item(key: string, type: string, options: Array<[string, string]> = [],
  source: SettingSource = SettingSource.ENGINE): SettingItem {
  const it = new SettingItem('scheme_form', '调频', key, source, type, key.substring(key.lastIndexOf('.') + 1), '说明', null);
  it.options = options.map(([v, l]) => new SettingOption(v, l));
  it.schemes = ['pinyin'];
  return it;
}

const freq = item('schema.pinyin.frequency.enabled', 'toggle');
const count = item('schema.pinyin.sentence_count', 'int');
const sep = item('schema.pinyin.separator', 'select', [['auto', '自动'], ["'", '单引号']]);

function values(eff: Array<[string, string]>, def?: Array<[string, string]>): [SchemeFormValues, FakeIo] {
  const io = new FakeIo(new Map(eff), new Map(def ?? eff));
  const v = new SchemeFormValues('pinyin', io, (k) => types.get(k) ?? null, null);
  v.load();
  return [v, io];
}

describe('SchemeFormValues', () => {
  it('setToDefaultSendsReset', () => {
    const [v, io] = values([[freq.key, 'false']], [[freq.key, 'true']]);
    expect(v.set(freq, true)).toBeNull();
    expect(io.calls).toEqual([[[], [freq.key]]]);
    expect(v.bool(freq)).toBe(true);
  });

  // 清单按整数滑块写（Int 30），方案默认是浮点（30.0）：按值相等，仍是恢复
  it('floatDefaultMatchesIntValue', () => {
    const half = item('schema.pinyin.frequency.half_life', 'int');
    const [v, io] = values([[half.key, '45.0']], [[half.key, '30.0']]);
    expect(v.set(half, 30)).toBeNull();
    expect(io.calls).toEqual([[[], [half.key]]]);
  });

  it('setOtherSendsSet', () => {
    const [v, io] = values([[count.key, '3']]);
    expect(v.set(count, 5)).toBeNull();
    expect(io.calls[0][0]).toEqual([new SchemeFormSet(count.key, ConfigValue.int(5))]);
    expect(v.int(count)).toBe(5);
  });

  it('summaryStaysPlainWhenChanged', () => {
    const [v] = values(
      [[sep.key, '"\'"'], [freq.key, 'true'], [count.key, '3']],
      [[sep.key, '"auto"'], [freq.key, 'true'], [count.key, '5']],
    );
    // 改过也不在行里加字：行高不随值变
    expect(v.summary(sep)).toBe('说明');
    expect(v.summary(freq)).toBe('说明');
    expect(v.summary(count)).toBe('说明');
    expect(v.choice(sep)).toBe("'");
  });

  it('resetAllResetsOnlyChangedKeys', () => {
    const [v, io] = values(
      [[freq.key, 'false'], [count.key, '3']],
      [[freq.key, 'true'], [count.key, '3']],
    );
    expect(v.customized([freq, count])).toEqual([freq]);
    expect(v.reset([freq, count])).toBeNull();
    expect(io.calls[0][1]).toEqual([freq.key]);
    expect(v.customized([freq, count])).toEqual([]);
  });

  it('presetsComeFromBuiltin', () => {
    const [v] = values([[count.key, '3']]);
    expect(v.presets()).toEqual(new Map([['schema.pinyin.english_merge.exact_position', 1]]));
  });

  it('androidItemsDelegateToGlobal', () => {
    const autoCap = item('ui.android.auto_cap', 'toggle', [], SettingSource.ANDROID);
    const written: Object[] = [];
    const global: ItemValues = {
      version: 0,
      available: () => true,
      visible: () => true,
      bool: () => true,
      int: () => 0,
      text: () => '',
      choice: () => '',
      summary: () => '全局',
      set: (_item, value) => { written.push(value); global.version++; return null; },
      customized: (items) => items,
      reset: () => null,
    };
    const io = new FakeIo(new Map(), new Map());
    const v = new SchemeFormValues('english', io, (k) => types.get(k) ?? null, global);
    v.load();
    expect(v.available(autoCap)).toBe(true);
    expect(v.bool(autoCap)).toBe(true);
    expect(v.summary(autoCap)).toBe('全局');
    const before = v.version;
    expect(v.set(autoCap, false)).toBeNull();
    expect(v.version, '改键盘项也要看得出变化').not.toBe(before);
    expect(written).toEqual([false]);
    expect(io.calls.length, '键盘项不经方案写口').toBe(0);
  });

  it('missingKeyIsNotAvailable', () => {
    const [v] = values([[freq.key, 'true']]);
    expect(v.available(freq)).toBe(true);
    expect(v.available(count)).toBe(false);
  });
});
