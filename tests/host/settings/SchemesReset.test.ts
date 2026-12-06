// 移植自安卓 app/src/test/.../settings/SchemesResetTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { parseToml } from '../_support/toml';
import { SchemeFormData, SchemeFormIo, SchemeFormSet } from '../../../entry/src/main/ets/settings/SchemeFormValues';
import { resetAllSchemes } from '../../../entry/src/main/ets/settings/SchemesReset';

class Io implements SchemeFormIo {
  resets = new Map<string, string[]>();

  constructor(private forms: Map<string, [string, string]>) {}

  load(id: string): SchemeFormData {
    const f = this.forms.get(id);
    if (f === undefined) {
      throw new Error('NoSuchElement: ' + id);
    }
    return new SchemeFormData(parseToml(f[0]), parseToml(f[1]), {}, []);
  }

  apply(id: string, _sets: SchemeFormSet[], resets: string[]): void {
    this.resets.set(id, resets);
  }
}

describe('SchemesReset', () => {
  it('resetsOnlyChangedKeysAndBehaviorOfEveryScheme', () => {
    const io = new Io(new Map<string, [string, string]>([
      ['pinyin', ['"schema.pinyin.a" = 1\n"schema.pinyin.b" = true', '"schema.pinyin.a" = 2\n"schema.pinyin.b" = true']],
      ['wubi86', ['"schema.codetable.c" = 1', '"schema.codetable.c" = 1']],
    ]));
    const behavior: string[] = [];
    const changed = resetAllSchemes(['pinyin', 'wubi86'], io, (id) => { behavior.push(id); });
    expect(io.resets).toEqual(new Map([['pinyin', ['schema.pinyin.a']]]));
    expect(behavior, '自定义行为每个方案都清').toEqual(['pinyin', 'wubi86']);
    expect(changed).toBe(1);
  });

  it('oneSchemeFailingDoesNotStopOthers', () => {
    const io = new Io(new Map<string, [string, string]>([['ok', ['"schema.pinyin.a" = 1', '"schema.pinyin.a" = 2']]]));
    const changed = resetAllSchemes(['missing', 'ok'], io, () => {});
    expect(io.resets.get('ok')).toEqual(['schema.pinyin.a']);
    expect(changed).toBe(1);
  });
});
