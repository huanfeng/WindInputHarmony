// 设置页的值：按设置项的来源分两条路读写（移植自安卓 settings/SettingsValues.kt）。
//
// - 引擎项：读核心的配置快照（四层合并后的生效值），写走 `config_set`，写完发 ReloadConfig
//   让核心即时重读。不能写键盘自己的 keyboard.toml——引擎根本不读那个文件。
// - 键盘项：读写 UserConfig，下次弹出键盘时重读。
//
// 核心未就绪（core 为 null）时引擎项一律不显示：显示一个读不到值、写了也没用的开关，比不显示更糟。
// 核心经 ConfigBackend 接口调用（UI 层用绑定层 WindCore 实现；快照 / 出厂默认已是转好的 TomlTable），
// 本模块不 import 绑定层。安卓的 `@Synchronized` 在 JS 单线程下不需要；`version` 是普通字段，
// 界面层按它触发重绘。

import { TomlTable } from '../common/Toml';
import { UserConfig } from '../core/UserConfig';
import { flattenConfig, sameFlatValue } from './ConfigSnapshot';
import {
  ConfigException, ConfigValue, ItemValues, RawValue, WarnFn, configErrorText, configValueOf,
  rawConfigValue, isTrueValue, valueToString, toLongStrict,
} from './ItemValues';
import { SettingItem, SettingSource } from './SettingsManifest';

/** 注册表一项：键与类型（bool / int / float / str / enum / str_list …） */
export class ConfigFieldInfo {
  key: string;
  ty: string;

  constructor(key: string, ty: string) {
    this.key = key;
    this.ty = ty;
  }
}

/** 设置页对核心的需要（绑定层 WindCore 的子集）；写入失败抛 ConfigException */
export interface ConfigBackend {
  configRegistry(): ConfigFieldInfo[];
  /** 四层合并后的生效配置 */
  configSnapshot(): TomlTable;
  /** 出厂默认配置 */
  configDefaults(): TomlTable;
  configSet(key: string, value: ConfigValue): void;
  /** 发 EngineCommand.ReloadConfig */
  reloadConfig(): void;
}

/** 「显示实体键盘设置」开关的键（键盘项，出厂关）：hardware 的项靠它放出来 */
export const HARDWARE_GATE: string = 'ui.android.show_hardware_options';

/**
 * 清单与安卓共用，但鸿蒙没有对应能力、这边不显示的项（docs/parity.md「平台差异决定」）：
 * - 振动高级选项：振动原语、调幅脉冲、马达唤醒 / 预热、振动类别都是安卓 Vibrator 的调校；鸿蒙 KeyVibrator
 *   只有预置效果 + 强度、退回时长两档，没有这些旋钮。
 * - 导航条避让：鸿蒙输入法面板由系统定位、自己避让，没有安卓那种 insets 兼容问题。
 * - 联想「模型排序」：安装包不带联想小模型（assoc_nn.bin），开关拨了也不起作用；带上模型后从这里去掉。
 */
export const HARMONY_HIDDEN_KEYS: Set<string> = new Set<string>([
  'ui.android.haptic_mode', 'ui.android.haptic_primitive', 'ui.android.haptic_pulse_ms',
  'ui.android.haptic_wake_ms', 'ui.android.haptic_warmup', 'ui.android.haptic_usage',
  'ui.android.nav_avoid',
  'input.association.model',
]);

const CORE_NOT_READY: string = '输入法核心未就绪';

/** 值严格等于布尔 true（安卓的 `== true`，字符串 "true" 不算） */
function isBoolTrue(v: Object | undefined | null): boolean {
  return typeof v === 'boolean' && (v as boolean);
}

export class SettingsValues implements ItemValues {
  /** 值变化的版本号：写入后递增，界面据此重组 */
  version: number = 0;
  private userConfig: UserConfig;
  private core: ConfigBackend | null;
  private warn: WarnFn | null;
  private engine: Map<string, Object> = new Map<string, Object>();
  /** 出厂默认（摊平）：页面「恢复默认」的比较基准与写回值 */
  private defaults: Map<string, Object> = new Map<string, Object>();
  /** 核心注册表：键 → 类型 */
  private types: Map<string, string> = new Map<string, string>();

  /** 电脑形态（deviceType 2in1）：desktop 项只在这时显示 */
  desktopForm: boolean = false;

  constructor(userConfig: UserConfig, core: ConfigBackend | null, warn: WarnFn | null = null) {
    this.userConfig = userConfig;
    this.core = core;
    this.warn = warn;
  }

  /** 绕过 set 改了配置文件之后（恢复默认设置）让界面重读 */
  touch(): void {
    this.version++;
  }

  get engineReady(): boolean {
    return this.core !== null && this.types.size > 0;
  }

  /** 键盘配置的原值（不经清单） */
  keyboardValues(): Map<string, Object> {
    return this.userConfig.readAll();
  }

  /** 在配置锁里读改写键盘配置（方案设置页的九宫格开关这类不在清单里的值） */
  editKeyboard(block: (values: Map<string, Object>) => void): void {
    this.userConfig.edit(block);
    this.version++;
  }

  /** 核心注册表里这个键的类型；方案表单写入时按它转换值 */
  typeOf(key: string): string | null {
    const t = this.types.get(key);
    return t === undefined ? null : t;
  }

  /** 读核心的注册表与快照 */
  load(): void {
    const c = this.core;
    if (c === null) {
      return;
    }
    const types = new Map<string, string>();
    for (const f of c.configRegistry()) {
      types.set(f.key, f.ty);
    }
    this.types = types;
    try {
      this.engine = flattenConfig(c.configSnapshot());
    } catch (e) {
      this.log('配置快照解析失败：' + (e as Error).message);
      this.engine = new Map<string, Object>();
    }
    try {
      this.defaults = flattenConfig(c.configDefaults());
    } catch (e) {
      this.log('出厂默认解析失败：' + (e as Error).message);
      this.defaults = new Map<string, Object>();
    }
    this.version++;
  }

  private log(msg: string): void {
    if (this.warn !== null) {
      this.warn(msg);
    }
  }

  /**
   * 这一项现在能不能显示：键盘项总能；引擎项要核心就绪且键在注册表里。
   * 清单里写错的引擎键在这里被挡掉并记一条警告——不显示一个「点了没反应」的开关。
   */
  available(item: SettingItem): boolean {
    if (item.source === SettingSource.ANDROID) {
      return true;
    }
    if (!this.engineReady) {
      return false;
    }
    const known = this.types.has(item.key);
    if (!known) {
      this.log('设置清单里的引擎键不在核心注册表里：' + item.key);
    }
    return known;
  }

  /**
   * 这一项现在该不该显示：enabledWhen 指向的开关关着就藏起来。
   * 照电脑版的 enabled_when，只是电脑版置灰、手机上直接不显示——屏幕小，一列灰掉的选项只是噪声。
   * 逐级看：依赖的开关自己被收起（它的依赖关着）时本项也收起。
   */
  visible(item: SettingItem, all: SettingItem[]): boolean {
    return this.visibleAt(item, all, 0);
  }

  private visibleAt(item: SettingItem, all: SettingItem[], depth: number): boolean {
    if (item.hardware && !isBoolTrue(this.userConfig.readAll().get(HARDWARE_GATE))) {
      return false;
    }
    if (item.desktop && !this.desktopForm) {
      return false;
    }
    if (HARMONY_HIDDEN_KEYS.has(item.key)) {
      return false;
    }
    const dep = item.enabledWhen;
    if (dep === null) {
      return true;
    }
    let depItem: SettingItem | null = null;
    for (const it of all) {
      if (it.key === dep) {
        depItem = it;
        break;
      }
    }
    if (depItem === null) {
      return true;
    }
    // 清单解析时不查环；写成环也只是收起，不会栈溢出
    return this.bool(depItem) && (depth >= 8 || this.visibleAt(depItem, all, depth + 1));
  }

  private raw(item: SettingItem): Object | null {
    if (item.source === SettingSource.ENGINE) {
      const v = this.engine.get(item.key);
      return v === undefined ? null : v;
    }
    const v = this.userConfig.readAll().get(item.key);
    return v === undefined ? item.defaultValue : v;
  }

  bool(item: SettingItem): boolean {
    return RawValue.bool(this.raw(item));
  }

  int(item: SettingItem): number {
    return RawValue.int(this.raw(item));
  }

  /** text 项的当前值：列表型配置拼成空格分隔的一行 */
  text(item: SettingItem): string {
    return RawValue.text(this.raw(item));
  }

  /** select 的当前值，与选项的 value 同形（字符串） */
  choice(item: SettingItem): string {
    return RawValue.choice(this.raw(item));
  }

  summary(item: SettingItem): string | null {
    return item.summary;
  }

  /**
   * 写入。返回错误说明（成功为 null）。
   * 安卓里串行（连点「简入繁出」「繁入简出」时两次写会并行）靠 @Synchronized；JS 单线程里一次写
   * 同步做完，不会交错。
   */
  set(item: SettingItem, value: Object): string | null {
    // 二选一：打开本项时先关掉另一项（两边都是引擎项，一次重载）
    const partner = item.exclusiveWith !== null && isTrueValue(value) ? item.exclusiveWith : null;
    let err: string | null = null;
    if (item.source === SettingSource.ENGINE) {
      err = this.setEngine(item.key, value, partner);
    } else {
      this.userConfig.put(item.key, androidValue(item, value));
    }
    this.version++;
    return err;
  }

  customized(items: SettingItem[]): SettingItem[] {
    const kb = this.userConfig.readAll();
    return items.filter((item: SettingItem) => {
      if (item.source === SettingSource.ENGINE) {
        return this.defaults.has(item.key) && this.engine.has(item.key) &&
          !sameFlatValue(this.engine.get(item.key), this.defaults.get(item.key));
      }
      const cur = kb.get(item.key);
      return cur !== undefined && valueToString(cur) !== (item.defaultValue === null ? 'null' : valueToString(item.defaultValue));
    });
  }

  /**
   * 恢复默认：引擎项把出厂值写回（核心写入等于出厂值时直接删键，与电脑版「恢复默认」同效），
   * 一次重载；键盘项删键。
   */
  reset(items: SettingItem[]): string | null {
    const changed = this.customized(items);
    const engineItems: SettingItem[] = [];
    const kbKeys = new Set<string>();
    for (const it of changed) {
      if (it.source === SettingSource.ENGINE) {
        engineItems.push(it);
      } else {
        kbKeys.add(it.key);
      }
    }
    if (kbKeys.size > 0) {
      this.userConfig.removeIf((k: string) => kbKeys.has(k));
    }
    let err: string | null = null;
    if (engineItems.length > 0) {
      const c = this.core;
      if (c === null) {
        err = CORE_NOT_READY;
      } else {
        try {
          for (const item of engineItems) {
            c.configSet(item.key, rawConfigValue(this.typeOf(item.key), this.defaults.get(item.key) as Object));
          }
        } catch (e) {
          if (!(e instanceof ConfigException)) {
            throw e as Error;
          }
          this.log('恢复默认失败：' + e.message);
          err = configErrorText(e);
        } finally {
          // 成败都重载、重读：写了一半时界面也要与文件对得上
          this.reloadQuietly(c);
        }
      }
    }
    this.version++;
    return err;
  }

  private reloadQuietly(c: ConfigBackend): void {
    try {
      c.reloadConfig();
      this.engine = flattenConfig(c.configSnapshot());
    } catch (e) {
      this.log('重载配置失败：' + (e as Error).message);
    }
  }

  private setEngine(key: string, value: Object, turnOff: string | null): string | null {
    const c = this.core;
    if (c === null) {
      return CORE_NOT_READY;
    }
    const cv = configValueOf(this.typeOf(key), value);
    try {
      if (turnOff !== null && isBoolTrue(this.engine.get(turnOff))) {
        c.configSet(turnOff, ConfigValue.bool(false));
      }
      c.configSet(key, cv);
      c.reloadConfig();
      this.engine = flattenConfig(c.configSnapshot());
      return null;
    } catch (e) {
      if (!(e instanceof ConfigException)) {
        throw e as Error;
      }
      this.log('写入 ' + key + ' 失败：' + e.message);
      // 二选一的另一项可能已经写进去了：重载并刷新快照，界面才和文件对得上
      this.reloadQuietly(c);
      return configErrorText(e);
    }
  }
}

/** 键盘项按默认值的类型存：默认是整数的 select（如长按速度）存成整数，Service 按整数读 */
function androidValue(item: SettingItem, value: Object): Object {
  const d = item.defaultValue;
  if (typeof d === 'boolean') {
    return isTrueValue(value);
  }
  if (typeof d === 'number') {
    return toLongStrict(valueToString(value));
  }
  return valueToString(value);
}
