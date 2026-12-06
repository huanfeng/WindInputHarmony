// 输入方案条目（同安卓 core/ImeSession.kt 的 SchemaEntry，方案选择器数据源）的最小本地类型。
// index 即下发给引擎的选择下标。完整的核心会话类型属于别的区；那边落地后可改成引用那边的。

export class SchemaEntry {
  index: number;
  id: string;
  name: string;
  iconLabel: string;
  active: boolean;

  constructor(index: number, id: string, name: string, iconLabel: string, active: boolean) {
    this.index = index;
    this.id = id;
    this.name = name;
    this.iconLabel = iconLabel;
    this.active = active;
  }

  /** 同 Kotlin data class 的 copy(active = …)：测试里按「谁是当前方案」派生列表 */
  withActive(active: boolean): SchemaEntry {
    return new SchemaEntry(this.index, this.id, this.name, this.iconLabel, active);
  }
}
