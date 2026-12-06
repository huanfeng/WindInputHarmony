// 设置区测试共用：读 rawfile 里的清单与许可证目录（安卓测试读 src/main/assets，鸿蒙读 rawfile，内容同步自安卓）。
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { parseToml } from '../_support/toml';
import { parseManifest, SettingsManifestData } from '../../../entry/src/main/ets/settings/SettingsManifest';

export const RAWFILE = resolve(__dirname, '../../../entry/src/main/resources/rawfile');

export function readRaw(rel: string): string {
  return readFileSync(resolve(RAWFILE, rel), 'utf8');
}

let cached: SettingsManifestData | null = null;

/** 随包的 settings_manifest.toml（懒加载，对应安卓的 `by lazy`） */
export function bundledManifest(): SettingsManifestData {
  if (cached === null) {
    cached = parseManifest(parseToml(readRaw('data/settings_manifest.toml')));
  }
  return cached;
}
