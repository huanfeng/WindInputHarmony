// 纯逻辑模块汇总（Layout 区）：每个模块一行 side-effect import，接进 hvigor 编译图做 ArkTS 检查。
// 见 ../PureModules.ets。按字母序追加。
import '../../keyboard/KeyboardLayout';
import '../../keyboard/LayoutIds';
import '../../keyboard/LayoutRepository';
import '../../keyboard/LayoutTweaks';
import '../../keyboard/TomlStrict';
import '../../keyboard/keymap/KeyTemplate';
import '../../keyboard/keymap/Keymap';
import '../../keyboard/keymap/KeymapMerge';
import '../../keyboard/keymap/KeymapParser';
import '../../keyboard/keymap/KeymapPresets';
import '../../keyboard/keymap/KeymapRepository';
import '../../keyboard/keymap/KeymapWriter';
import '../../panels/SymbolPages';
