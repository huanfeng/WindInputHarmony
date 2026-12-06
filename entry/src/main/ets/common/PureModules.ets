// 纯逻辑模块汇总：把每个 host 可测的 .ets 模块接进 hvigor 的编译图。
//
// hvigor 只检查被引用到的文件；纯逻辑模块在功能接上之前没人 import，ArkTS 严格模式的违例
// 会一直藏着，直到接线那天才爆。这里逐个 re-export，EntryAbility 引用本文件，保证它们每次构建都过 ArkTS 检查。
// 新增纯逻辑模块时在这里加一行（按目录分组、字母序）。

export * from './Toml';
export * from '../keyboard/TapHit';
