import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect, it } from 'vitest';

// 应用市场的版本名只收数字与点，不能带 -beta 之类的后缀
it('versionNameIsNumeric', () => {
  const text = readFileSync(join(__dirname, '../../../AppScope/app.json5'), 'utf8');
  expect(text.match(/"versionName":\s*"([^"]+)"/)?.[1]).toMatch(/^\d+(\.\d+)+$/);
});
