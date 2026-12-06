// 出厂键位预设（移植自安卓 KeymapPresets.kt）：`data/keymap_presets/<id>.toml`，格式同 keymap.toml。
// 设置项 `ui.android.keymap_preset` 选其一；DEFAULT = 不套任何预设（出厂键盘，一键不改）。
// 选项文案在 settings_manifest.toml，这里只管 id 的校验——认不出的 id 一律当默认。

export class KeymapPresets {
  static readonly DEFAULT: string = 'default';
  static readonly SETTING_KEY: string = 'ui.android.keymap_preset';

  static readonly IDS: string[] = ['cn_marks', 'cn_brackets', 'edit_swipe_down'];

  static fileFor(id: string): string | null {
    return KeymapPresets.IDS.indexOf(id) >= 0 ? `keymap_presets/${id}.toml` : null;
  }
}
