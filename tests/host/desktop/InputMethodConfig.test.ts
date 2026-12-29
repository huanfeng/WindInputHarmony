// 系统输入法列表里只有「清风输入法」一项，方案在键盘里切换
import { readFileSync } from 'fs';
import { resolve } from 'path';
import { expect, it } from 'vitest';

const RES = resolve(__dirname, '../../../entry/src/main/resources');

it('只声明一个子类型，名字与图标资源都在', () => {
  const cfg = JSON.parse(readFileSync(resolve(RES, 'base/profile/input_method_config.json'), 'utf8'));
  expect(cfg.subtypes).toHaveLength(1);
  const sub = cfg.subtypes[0] as { label: string; icon: string };
  const strings = JSON.parse(readFileSync(resolve(RES, 'base/element/string.json'), 'utf8')).string as { name: string; value: string }[];
  expect(strings.find((s) => s.name === sub.label.replace('$string:', ''))?.value).toBe('清风输入法');
  expect(() => readFileSync(resolve(RES, `base/media/${sub.icon.replace('$media:', '')}.svg`))).not.toThrow();
});
