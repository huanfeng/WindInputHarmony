// 输入法扩展入口（module.json5 里 type = inputMethod）。生命周期全部转给 ImeController，
// 这里不放逻辑：扩展对象由系统创建，单例里的状态才能被面板页拿到。

import { InputMethodExtensionAbility } from '@kit.IMEKit';
import { Want } from '@kit.AbilityKit';
import { ImeController } from './ImeController';

export default class InputMethodService extends InputMethodExtensionAbility {
  onCreate(want: Want): void {
    ImeController.get().onCreate(this.context);
  }

  onDestroy(): void {
    ImeController.get().onDestroy();
  }
}
