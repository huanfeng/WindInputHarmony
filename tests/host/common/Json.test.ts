import { describe, expect, it } from 'vitest';
import {
  itemString, jsonArray, jsonBool, jsonCopy, jsonHas, jsonInt, jsonIntOrNull, jsonIsNull, jsonObject,
  jsonString, jsonWithout, parseJsonObject,
} from '../../../entry/src/main/ets/common/Json';

describe('Json 读取', () => {
  const o = parseJsonObject('{"s":"x","n":3.9,"b":true,"nil":null,"o":{"k":1},"a":["p",2]}')!;

  it('标量按类型取，缺省值兜底', () => {
    expect(jsonString(o, 's')).toBe('x');
    expect(jsonString(o, 'n')).toBe('');
    expect(jsonString(o, 'missing', 'd')).toBe('d');
    expect(jsonInt(o, 'n')).toBe(3);
    expect(jsonInt(o, 's', 7)).toBe(7);
    expect(jsonBool(o, 'b')).toBe(true);
    expect(jsonBool(o, 'missing', true)).toBe(true);
  });

  it('null 与缺失都算 isNull，但 has 区分', () => {
    expect(jsonIsNull(o, 'nil')).toBe(true);
    expect(jsonIsNull(o, 'missing')).toBe(true);
    expect(jsonIsNull(o, 's')).toBe(false);
    expect(jsonHas(o, 'nil')).toBe(true);
    expect(jsonHas(o, 'missing')).toBe(false);
    expect(jsonIntOrNull(o, 'nil')).toBeNull();
    expect(jsonIntOrNull(o, 'n')).toBe(3);
  });

  it('对象与数组', () => {
    expect(jsonObject(o, 'o')).toEqual({ k: 1 });
    expect(jsonObject(o, 'a')).toBeNull();
    expect(jsonArray(o, 'a')).toEqual(['p', 2]);
    expect(jsonArray(o, 'o')).toBeNull();
    expect(itemString(jsonArray(o, 'a')![1])).toBe('');
    expect(itemString(jsonArray(o, 'a')![0])).toBe('p');
  });

  it('坏 JSON 与非对象顶层返回 null', () => {
    expect(parseJsonObject('不是 JSON')).toBeNull();
    expect(parseJsonObject('[1]')).toBeNull();
    expect(parseJsonObject('null')).toBeNull();
    expect(parseJsonObject('')).toBeNull();
  });

  it('jsonWithout 保序去键、不动原对象', () => {
    const w = jsonWithout(o, 's');
    expect(Object.keys(w)).toEqual(['n', 'b', 'nil', 'o', 'a']);
    expect(jsonHas(o, 's')).toBe(true);
    expect(jsonCopy(o)).toEqual(o);
  });
});
