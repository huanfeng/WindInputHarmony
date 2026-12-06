// 纯逻辑模块汇总：把每个 host 可测的 .ets 模块接进 hvigor 的编译图。
//
// hvigor 只检查被引用到的文件；纯逻辑模块在功能接上之前没人 import，ArkTS 严格模式的违例
// 会一直藏着，直到接线那天才爆。EntryAbility 引用本文件，保证它们每次构建都过 ArkTS 检查。
//
// 按功能区分文件（pure/*.ets），各区并行开发时不互相改同一个文件。用 side-effect import
// 而不是 export *：后者遇到同名导出会报冲突。

import './Toml';
import '../core/DeferredSession';
import '../inputmethod/ViewContracts';
import '../keyboard/TapHit';
import './pure/Ipc';
import './pure/Keyboard';
import './pure/Layout';
import './pure/Skin';
import './pure/Service';
import './pure/Settings';
import './pure/Sync';
