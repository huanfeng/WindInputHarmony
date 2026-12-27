import { describe, expect, it } from 'vitest';
import { ImeChoice, ImeInfo, imeChoices } from '../../../entry/src/main/ets/inputmethod/ImeChoices';

const row = (c: ImeChoice): string => `${c.index}:${c.label}${c.current ? '*' : ''}`;

describe('ImeChoices', () => {
  it('listsEnabledImesAndMarksCurrent', () => {
    const list = [new ImeInfo('com.sys.ime', '系统输入法'), new ImeInfo('com.windinput.ime', '清风输入法')];
    expect(imeChoices(list, 'com.windinput.ime').map(row)).toEqual(['0:系统输入法', '1:清风输入法*']);
  });

  // 系统可能按扩展各报一条：同一个应用只列一次，下标仍指向第一条
  it('sameAppListedOnce', () => {
    const list = [new ImeInfo('com.a', 'A'), new ImeInfo('com.a', 'A2'), new ImeInfo('com.b', 'B')];
    expect(imeChoices(list, '').map(row)).toEqual(['0:A', '2:B']);
  });

  it('missingLabelFallsBackToPackageTail', () => {
    const list = [new ImeInfo('com.vendor.keyboard', '  '), new ImeInfo('', '无包名')];
    expect(imeChoices(list, '').map(row)).toEqual(['0:keyboard']);
  });
});
