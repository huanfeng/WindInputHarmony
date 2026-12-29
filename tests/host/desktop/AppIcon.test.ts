// 应用市场对图标的要求：前景、背景两层，都是 1024×1024 的正方形 PNG，背景不含透明像素
import { readFileSync } from 'fs';
import { resolve } from 'path';
import { expect, it } from 'vitest';

const ROOT = resolve(__dirname, '../../..');
const MEDIA = resolve(ROOT, 'AppScope/resources/base/media');
const COLOR_RGB = 2;
const COLOR_RGBA = 6;

/** PNG 文件头里的宽、高、颜色类型 */
function header(name: string): number[] {
  const b = readFileSync(resolve(MEDIA, `${name}.png`));
  return [b.readUInt32BE(16), b.readUInt32BE(20), b[25]];
}

it('应用图标是符合规格的分层资源', () => {
  expect(readFileSync(resolve(ROOT, 'AppScope/app.json5'), 'utf8')).toContain('"icon": "$media:layered_image"');
  const layers = JSON.parse(readFileSync(resolve(MEDIA, 'layered_image.json'), 'utf8'))['layered-image'];
  expect(layers).toEqual({ background: '$media:background', foreground: '$media:foreground' });
  expect(header('background')).toEqual([1024, 1024, COLOR_RGB]);
  expect(header('foreground')).toEqual([1024, 1024, COLOR_RGBA]);
});
