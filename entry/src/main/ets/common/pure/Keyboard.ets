// 纯逻辑模块汇总（Keyboard 区）：每个模块一行 side-effect import，接进 hvigor 编译图做 ArkTS 检查。
// 见 ../PureModules.ets。按字母序追加。
import '../../core/CoreGuard';
import '../../core/HiddenSchemas';
import '../../core/KeyDropStats';
import '../../core/LearningPolicy';
import '../../core/LogLevel';
import '../../core/SchemaEntry';
import '../../keyboard/BackspaceGestureMachine';
import '../../keyboard/CandidateText';
import '../../keyboard/HardwareKeys';
import '../../keyboard/KeyHaptics';
import '../../keyboard/NumberSideSymbols';
import '../../keyboard/OneHandStrip';
import '../../keyboard/Punct';
import '../../keyboard/SymbolAction';
import '../../keyboard/T9Availability';
import '../../keyboard/T9SideSymbols';
import '../../keyboard/ToolbarItem';
import '../../keyboard/ToolbarPinEdit';
import '../../panels/KeyboardChoices';
import '../../panels/QuickPanelTile';
import '../../service/AssocHold';
import '../../service/DeleteUndo';
import '../../service/SchemaSubtypes';
