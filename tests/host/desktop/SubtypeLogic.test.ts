// 子类型 ↔ 方案的对应（鸿蒙独有：任务栏输入法指示）。
import { readFileSync } from 'fs';
import { resolve } from 'path';
import { describe, expect, it } from 'vitest';
import { ENGLISH_SUBTYPE_ID, SUBTYPE_SCHEMA_IDS, subtypeIdFor } from '../../../entry/src/main/ets/desktop/SubtypeLogic';

const RES = resolve(__dirname, '../../../entry/src/main/resources');

describe('SUBTYPE_SCHEMA_IDS', () => {
  it('与 input_method_config.json 声明的子类型一一对应，且图标、名字资源都在', () => {
    const cfg = JSON.parse(readFileSync(resolve(RES, 'base/profile/input_method_config.json'), 'utf8'));
    const subs = cfg.subtypes as { id: string; label: string; icon: string }[];
    expect(subs.map((s) => s.id)).toEqual(SUBTYPE_SCHEMA_IDS);
    const strings = JSON.parse(readFileSync(resolve(RES, 'base/element/string.json'), 'utf8'))
      .string.map((s: { name: string }) => s.name);
    for (const s of subs) {
      expect(strings).toContain(s.label.replace('$string:', ''));
      expect(() => readFileSync(resolve(RES, `base/media/${s.icon.replace('$media:', '')}.svg`))).not.toThrow();
    }
  });

  it('内置方案都有子类型（数据目录里的 *.schema.toml）', () => {
    for (const id of SUBTYPE_SCHEMA_IDS) {
      expect(() => readFileSync(resolve(RES, `rawfile/data/schemas/${id}.schema.toml`))).not.toThrow();
    }
  });
});

describe('subtypeIdFor', () => {
  it('跟当前方案', () => {
    expect(subtypeIdFor('pinyin', false)).toBe('pinyin');
    expect(subtypeIdFor('english', false)).toBe(ENGLISH_SUBTYPE_ID);
  });

  it('中文方案下的英文模式显示「英」', () => {
    expect(subtypeIdFor('wubi86', true)).toBe(ENGLISH_SUBTYPE_ID);
  });

  it('导入的方案没有子类型：null（指示不动）', () => {
    expect(subtypeIdFor('xhup', false)).toBeNull();
    expect(subtypeIdFor(null, false)).toBeNull();
  });
});
