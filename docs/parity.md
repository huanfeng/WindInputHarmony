# 安卓 ⇄ 鸿蒙 功能对照

**目标**：鸿蒙版完整移植安卓版全部功能；凡平台支持的，两端**行为一致**（文案、默认值、阈值、时序、边界情况）。
本文件是对照的总账：每个功能点在哪里实现、靠什么证明一致。

对照基线：WindInputAndroid `7572c0f`（2026-12-10，v0.6.0-beta.1）。安卓侧后续有改动时，按 `git log 7572c0f..` 增补本表。

## 安卓 0.6.0 新增（2026-12-11 盘点，2026-12-29 更新）

| 功能 | 安卓 | 状态 |
| --- | --- | --- |
| 设备互联：局域网剪贴板同步、互通圈与配对码、对端状态 | ClipSync*, PeerState, NotifyGate（32be9a5、9f849b4） | 🚧 `ipc/LinkHub.ets`、`ipc/LinkPlatformIo.ets`、`inputmethod/SystemClip.ets`、`core/Clip*.ets`、`settings/sync/Clip*.ets`、`settings/ui/SyncClipCards.ets`；证据：host `LinkHub.test.ts` 等、Rust `sync_handle.rs`。**未在模拟器或真机上跑过**，局域网发现与两台设备互通未验证；做法上的差别见「平台差异决定」 |
| 系统分享「发送到（清风）」、互传任意文件 | Share*, Transfer*（993f066、e16055d） | 🚧 `shareability/`、`pages/ShareTo.ets`、`settings/LinkClient.ets`、`settings/ui/TransferScreens.ets`、`core/Transfer*.ets`；证据：host `ShareModel.test.ts`、`ShareInput.test.ts`、`TransferBoard.test.ts` 等。**未在模拟器或真机上跑过** |
| 同步页改版（整行点进的子页、向导每步一页）、同步密钥查看 / 复制 / 更换 | SyncKeyCard, SyncKeyModel（23c33d3、50288b0） | 🚧 `settings/ui/Sync*.ets`、`settings/sync/{SyncKeyModel,KeyUiState,SyncPageModel}.ets`；证据：host `KeyUiState.test.ts`、`SyncLinkWizard.test.ts` 等。界面未在模拟器上跑过 |
| 未捕获异常记录（诊断信息里的崩溃段）、界面轨迹 | CrashLog, UiTrace | ⬜ |
| 逗号句号选候选、粘贴建议停留时间、码表「切分输入」 | fef17a6、993f066、ebaf749 | ✅ 90d768e |
| 振动高级选项（原语 / 调幅 / 唤醒 / 预热 / 类别） | 7471963 | ⛔ 安卓 Vibrator 专有调校，鸿蒙不显示（`HARMONY_HIDDEN_KEYS`） |

## 安卓 0.6.0 之后新增

| 功能 | 安卓 | 状态 |
| --- | --- | --- |
| 按键纠错：把编码键（26 键字母、九宫格数字键）的位置与每次按键的落点交给核心；设置里的开关、强度、码表空码、漏键与多键、适应按键习惯、九宫格；「清空按键习惯」 | 6802826 … e0e045e（`onKeyTouch` / `onKeyGeometry`、`TouchHabitSection.kt`） | ✅ `keyboard/TouchCode.ets`、`KeyboardLogic.codeKeyGeometry`、`DeferredSession.noteTouch / setKeyGeometry`、`TouchHabitSection`；证据：host `TouchCode.test.ts`、`KeyboardLogic.test.ts`（letter_tap_reports… 等三条）、`DeferredSession.test.ts`（键位、落点两条）、Rust `key_flow.rs::press_at_recalls_neighbor_key_word`、模拟器 [101]（`emu-cases/touch-proximity.sh`）；设置页的「清空按键习惯」未在模拟器上点过 |
| 命令短语按组展示、整组开关、短语分库（电脑上建的分库同步过来后可查看、开关、增删条目） | 2e5df85（`PhrasesSection.kt`） | 🚧 `settings/ui/PhrasesScreen.ets`、`DictPagesLogic.ets`，绑定层 phraseGroups / phraseLibs 一组方法；证据：host `PhraseSets.test.ts`、Rust `phrase_assets.rs`；模拟器 [46] 已按新页面改写，未跑 |
| 光标联想：挪动光标改字时按光标处的上下文出联想 | 7acfa3c（`cursorMoved`） | 🚧 `ImeController.reportCursor`、`DeferredSession.cursorMoved`；模拟器 [98] [98b]（`emu-cases/cursor-assoc.sh`，断言同安卓 [98] [99]）未跑 |
| 辅助码「每字最多辅码位数」「词组任意位置匹配」 | e55af67 | ✅ 清单驱动，方案表单页自动出现 |
| 联想「模型排序」 | 0332be0 | ⛔ 首版安装包不带联想小模型，开关按 `HARMONY_HIDDEN_KEYS` 隐藏；带上模型后去掉 |
| 键盘内提示：键盘开着时提示写在条区顶上的一行细字里，不弹 Toast 压住按键；切方案、中英、标点等键面看得到的状态不再提示；操作结果立即显示，出错用警示色；键盘收起、只用物理键盘、电脑形态时仍弹 Toast | 7230795 | ✅ `keyboard/NoticeQueue.ets`、`pages/Keyboard.ets` 的提示行；绑定层提示事件带类别（`noticeKind`）；host 单测 `NoticeQueue.test.ts`、模拟器 [99]（`emu-cases/keyboard-notice.sh`） |

切换输入法（鸿蒙独有的做法）：安卓弹系统选择框；鸿蒙的系统选择框接口已废弃，键盘里自己画一张卡片，列已启用的
输入法、点了直接切，末项「输入法设置」去系统的输入法页。设置首页的「启用输入法」「切换输入法」也都去那一页
（设置页不是当前输入法，切不了）。`inputmethod/ImeChoices.ets`、host 单测 `ImeChoices.test.ts`、模拟器 [100] [100a] [100b]
（`emu-cases/ime-switch.sh`）。鸿蒙 PC 上键盘没显示时没处画卡片，直接去系统设置「键盘」页，未实测。

键盘内提示的平台差异：提示行未接读屏的实时播报。收到剪贴板 / 图片 / 文件的后台消息已接上，未在模拟器上看过。

平台差异：坐标用 vp（安卓是像素），核心按键尺寸归一，结果相同。键缝里的点按，鸿蒙仍归同一行中心最近的键
（安卓按矩形边最近），未对齐。

## 状态图例

| 标记 | 含义 |
| --- | --- |
| ✅ | 已实现，且有下列「证据」之一通过 |
| 🚧 | 部分实现 / 实现了但证据未补齐 |
| ⬜ | 未开始 |
| ⛔ | 平台不支持或不适用（必须写明原因与替代） |
| 🔀 | 平台差异：行为按鸿蒙习惯调整（必须写明差异） |

## 一致性的三层证据

1. **Rust 绑定层**：`rust/wind-harmony/tests/` 逐文件移植 `wind-android/tests/`，同输入同断言。
2. **ArkTS 纯逻辑**：与平台无关的逻辑（手势状态机、布局/键位解析合并、皮肤解析、删除撤销、设置清单模型…）
   写成不依赖 `@kit.*` 的 `.ets` 模块，在 host 上用 vitest 跑（`pnpm test`），用例逐条移植安卓 `app/src/test`。
3. **端到端**：`scripts/emu-test.sh` 在鸿蒙模拟器上按**安卓同编号**跑 `emu-test` 用例（hdc uitest 点击 + 读输入框）。

另：设置页由同一份 `settings_manifest.toml` 驱动（随 `scripts/sync-data.sh` 从安卓仓同步），设置项文案/默认值/依赖天然一致。

## 功能清单（明细）

安卓侧逐项清单（含文件:行、阈值、默认值、易漏细节），由代码调研得出：

- [键盘与输入服务](parity/android-keyboard.md)：按键手势、布局、条区、输入框适配、配置键全集
- [面板与会话层](parity/android-panels-core.md)：快捷面板、键盘选择、展开候选、符号/表情/剪贴板/编辑面板、会话时序、持久化
- [设置与皮肤](parity/android-settings-skin.md)：设置导航树与逐字文案、方案/词库/同步/统计/更新/诊断、皮肤格式
  （ⓘ 全文与选项见 `entry/src/main/resources/rawfile/data/settings_manifest.toml`）

## 功能区对照总表

| 区 | 功能区 | 安卓参照 | 鸿蒙实现 | 阶段 | 状态 |
| --- | --- | --- | --- | --- | --- |
| R | Rust 绑定（WindCore 全部方法、方案包、同步句柄）+ tomlToJson、异步构造/命令 | rust/wind-android | rust/wind-harmony | 4 | ✅ wind-android/tests 全部移植（83 例）|
| C1 | 会话层：异步构造、未就绪直通、忙时排队、补设、CoreGuard | core/DeferredSession, RustSession, CoreGuard | core/DeferredSession | 4 | ✅ DeferredSession 已接线（ImeController）；CoreGuard 已移植 |
| C2 | 数据目录：data / userRoot(mobile/…) / localRoot、出厂数据安装 | core/DataDirs, AssetsInstaller | core/DataDirs | 4 | ✅ |
| C3 | 键盘配置 keyboard.toml（ui.android.*） | core/UserConfig | core/UserConfig | 4 | ✅ |
| K1 | 布局：TOML 三级解析、26 键/123/数字/九宫格、底行改写 | keyboard/KeyboardLayout, LayoutRepository, LayoutTweaks | keyboard/layout/ | 5 | ✅ |
| K2 | 键位覆盖 keymap：解析/合并/预设/模板/func | keyboard/keymap/* | keyboard/keymap/ | 5 | ✅ |
| K3 | 键盘视图：命中、漂移容差、rollover、按下高亮、角标、键面 | keyboard/KeyboardView | keyboard/KeyboardView（Canvas） | 5 | ✅（Canvas 自绘；键缝点按 TapHit） |
| K4 | 手势：长按气泡、上/下滑、空格移光标、Shift 双击锁定 | KeyboardView, KeyPopupManager | 同上 | 5 | ✅ |
| K5 | 退格手势：连删/扩选/上滑清空/下滑恢复、删除撤销 | BackspaceGesture*, service/DeleteUndo | keyboard/BackspaceGesture* | 5 | ✅ |
| K6 | 九宫格：编码键、读法栏、左列符号、分词键 | T9*, KeyboardView | keyboard/ | 5 | ✅ |
| K7 | 数字键盘左列符号、单手模式、横竖屏行高、留边 | NumberSideSymbols, OneHandStrip | keyboard/ | 5 | ✅ |
| K8 | 反馈：振动、按键音、按键预览 | KeyHaptics | keyboard/ | 5 | ✅（振动走预置效果 + 强度；安卓的振动高级选项不移植，见平台差异） |
| K9 | 皮肤运行时：调色板、几何、深浅色、内置皮肤、对比度 | skin/*, Palette | skin/ | 5 | ✅ |
| B1 | 条区三态：候选 / 剪贴板建议 / 工具栏，编码行 | BarView, CandidateBarView | bar/ | 6 | ✅ |
| B2 | 候选栏：滚动续取、rebuilt、注释、分段、点选判据 | CandidateBarView | bar/ | 6 | ✅ |
| B3 | 候选长按：提示卡、操作菜单、复制；拆字段用当前方案自带的字根字体 | CandidateMenuPopup, ZiGenFont | bar/ | 6 | 🚧 按方案换字根字体（`bar/ZiGenFonts.ets`，host `ZiGenFonts.test.ts`）未在模拟器上看过实际字形，其余 ✅ |
| B4 | 工具栏钉项（11 项、最多 5 个）、词库准备中、无痕标记 | ToolbarItem, BarView | bar/ | 6 | ✅ |
| P1 | 快捷面板（含编辑工具栏） | panels/QuickPanelWindow | panels/ | 6 | ✅ |
| P2 | 键盘选择面板 | panels/KeyboardSelectWindow, KeyboardChoices | panels/ | 6 | ✅ |
| P3 | 展开候选面板（读法栏） | panels/ExpandedCandidatesWindow | panels/ | 6 | ✅ |
| P4 | 分类符号页（常用 54 + symbol_pages.toml、锁定、最近） | panels/SymbolWindow, SymbolPages | panels/ | 6 | ✅ |
| P5 | 表情面板（8 类 + 最近） | panels/EmojiWindow, EmojiData | panels/ | 6 | ✅ |
| P6 | 剪贴板面板与存储（50 条、置顶、clipboard.json） | panels/ClipboardWindow, core/ClipboardStore | panels/, core/ | 6 | 🚧 来源标注、图片条目、粘贴控件（设备互联带来的部分）未在模拟器上跑过，其余 ✅ |
| P7 | 文本编辑面板（选择模式、撤销重做） | panels/TextEditingWindow | panels/ | 6 | ✅（撤销 / 重做见平台差异） |
| I1 | 输入框适配：密码直输、数字/电话框、回车键动作、学习暂停 | service, LearningPolicy | inputmethod/ | 4 | ✅（密码框见平台差异） |
| I2 | 组合态清理、光标前文、自动大写、自动空格、联想悬停 | service, AssocHold | inputmethod/ | 5 | ✅ |
| I3 | 中英键、切方案收尾、last_chinese_schema、首次方案卡片 | service | inputmethod/ | 5 | ✅ |
| I4 | 物理键盘（映射、吃键配对、只露条区） | HardwareKeys, service | inputmethod/ | 5 | 🚧 按键直连引擎已做；「只接实体键盘时只露条区」未做（鸿蒙无「接了实体键盘」的查询接口） |
| I5 | 系统子类型同步 | SchemaSubtypes | desktop/SubtypeLogic、ImeController.syncSubtype | 5 | 🚧 内置 6 个方案静态声明为子类型（电脑形态任务栏指示随方案、在任务栏菜单选了切方案）；导入方案无子类型 |
| S1 | 设置框架：清单驱动、engine/android 双来源、恢复默认、ⓘ | settings/SettingsActivity, SettingsManifest, SettingsValues | settings/ | 7 | ✅（含大屏分栏） |
| S2 | 方案管理：列表/启用/排序/详情表单/复制/删除/隐藏/导入 | SchemeSettingsScreen, SchemeImport* | settings/ | 7 | ✅（含切分输入组） |
| S3 | 词库：我的词条、添加、导入导出、统计；命令短语 | Dict*, PhrasesSection | settings/ | 7 | ✅ |
| S4 | 统计页 | StatsSection | settings/ | 7 | ✅ |
| S5 | 键盘侧专属页：键位编辑、数字符号、几何、皮肤、快捷来源、tooltip 分段、emoji 模块、联想学习 | Keymap*, Numpad*, Geometry, Skin, QuickSources… | settings/ | 7 | ✅ |
| S6 | 关于：隐私、许可、诊断、反馈、更新检查 | About, Privacy, Licenses, Diagnostics, Update* | settings/ | 7 | ✅（更新检查渠道待定） |
| S7 | 高级：日志级别、恢复默认（键盘/输入/方案） | ResetSection, SettingsReset | settings/ | 7 | ✅ |
| S8 | 首页引导（启用/切换/试一试）与试打页 | HomeScreen, TestPadActivity | pages/ | 7 | ✅（分栏时收成左栏一行） |
| Y1 | 数据同步（官方/WebDAV/S3、向导、设备、冲突、OAuth） | SyncModel, SyncSection, SyncHub, OAuthCallbackActivity | settings/sync/ | 8 | 🚧 官方 / WebDAV / S3、向导、设备、OAuth 回跳已做；同步页改版与「更换同步密钥」已跟进，改版后的界面未在模拟器上跑过 |

## 平台差异决定

| 安卓功能 | 鸿蒙处理 | 状态 |
| --- | --- | --- |
| 设置页与输入法服务同进程、直接共用核心（CoreAccess） | 鸿蒙输入法扩展独立进程 + 独立沙箱（实测），设置页不持核心，读写经请求/应答转发给输入法进程（见 architecture.md §3） | 🔀 |
| 用户层在 `getExternalFilesDir`（用户可用文件管理器直接改） | 鸿蒙沙箱外部不可见；`userRoot` 放 `filesDir/user`，提供导入/导出入口替代手改 | 🔀 |
| 系统输入法子类型（API34 附加子类型） | 鸿蒙子类型只能在 `input_method_config.json` 静态声明：只列内置方案（图标是镂空单字，任务栏按单色模板画），导入的方案没有子类型、指示停在上一个 | 🔀 |
| 设置页平板宽窗口左右分栏（SettingsLayout：非手机且宽 ≥ 600） | 同规则：Navigation 在 Split / Stack 间切换；平板与 PC / 二合一都分栏，PC 拖窄窗口退回单栏 | ✅ |
| 长按空格「语音输入」转发给系统语音输入法 | 待查鸿蒙是否有可转发的语音输入法 | 待定 |
| 导航条避让 `nav_avoid`、挖孔 insets | 鸿蒙由面板（Panel）承担避让，设置项不显示（`HARMONY_HIDDEN_KEYS`） | 🔀 |
| 更新检查：下载 APK 直链 | 发布路线已定：先直接发 HAP 试用，最终上架华为应用市场。更新检查改查 HAP 版本 / 跳应用市场，待做 | 待做 |
| 诊断包读 logcat | 应用读不到 hilog；自维护环形日志文件后打包 | 🔀 |
| 系统自动备份（backup_rules） | `BackupExtensionAbility` | 待定 |
| OAuth 回跳（Custom Tabs + 自定义 scheme） | `skills.uris` 接回跳；验证码登录方式兜底 | 待定 |
| 文件关联打开 .wpkg | `module.json5` skills 声明 uri/type | 待定 |
| 密码框直输（不进引擎、不学习） | ArkUI 密码框由系统安全键盘接管，第三方输入法收不到 inputStart（实测）；直输分支保留给拿得到的密码类 pattern | 🔀 |
| 剪贴板历史跳过敏感内容（安卓 IS_SENSITIVE） | 鸿蒙剪贴板无通用敏感标记；本包复制同步密钥 / 配置文本时在 PasteDataProperty.tag 打 CLIP_SENSITIVE_TAG 并设 LOCALDEVICE，输入法据此跳过；其它应用复制的密码无从识别 | 🔀 |
| 设备互联：自动读取其他应用复制的内容并发出 | 读系统剪贴板要 `READ_PASTEBOARD`（受限权限，须先向应用市场申请），输入法没有豁免，未获批前不声明。没有权限时剪贴板面板顶上放系统的粘贴控件，点一下读一次，进历史并发给同圈设备；剪贴板历史与粘贴建议也因此收不到其他应用复制的内容。代码按运行时是否授权切换，权限批下来后声明即可 | 🔀 未实测 |
| 设备互联：键盘收起后 10 分钟内复制的下次发出 | 键盘收起后输入法进程被系统回收，不保留；文案不写这一条 | 🔀 |
| 互传文件：前台服务保活、通知栏进度与取消 | 输入法扩展不能申请长时任务。键盘收起且「互传记录」没开着时进程被回收，**传输会中断**；界面写明 | 🔀 |
| 互传文件：收到后自动存进「下载/清风接收」，点通知打开文件或目录 | 扩展写不了公共目录：先放应用私有目录并登记，通知点进「互传记录」，点「保存」后存进「下载/包名」。没有「打开接收文件夹」与「点通知打开」设置（系统没有打开指定目录的接口） | 🔀 |
| 互传文件：通知上的「接受 / 拒绝」、通知不可用时自动弹出接收页 | 通知只带点击进页；通知不可用时在键盘上提示去「互传记录」确认，不自动跳页（鸿蒙上是整页设置，会收起键盘打断输入） | 🔀 |
| 分享入口随「文件互传」开关显示 / 隐藏 | 鸿蒙的分享入口是静态声明，一直在；没开时页面说明原因 | 🔀 |
| 点选同步来的图片：输入框支持时直接插入 | InputClient 没有插入图片的接口，一律写进系统剪贴板并提示长按粘贴 | 🔀 |
| 组播锁、开着本机热点时也能互联 | 没有公开的组播锁接口（是否影响发现未实测）；应用看不到热点网卡，只开热点、没连 Wi-Fi 时不启动互联 | 🔀 |
| 同步与互联要求能联网 | 系统的「基础访问模式」可能限制输入法联网，应用只能查不能改：同步页查到时提示去系统设置开启完整访问 | 🔀 未实测 |
| 编辑面板撤销 / 重做（发 Ctrl+Z / Ctrl+Shift+Z） | InputClient 不能发按键，ExtendAction 无 UNDO/REDO（实测硬发 1、2 无效）；按钮只弹「此输入框不支持撤销」 | 🔀 |


## Android 单元测试对照（77 个文件）

| 安卓测试 | 用例数 | 鸿蒙对应 | 状态 |
| --- | --- | --- | --- |
| keyboard/A11yActionTest.kt | 2 | 端到端（无障碍虚拟节点，Stage 5 Canvas 键盘的读屏支持）| ⬜ |
| keyboard/MultiTouchTest.kt | 4 | 端到端（多指 rollover，Stage 5）| ⬜ |
| core/BackupRulesTest.kt | 5 | 待「系统备份」平台差异定案 | ⬜ |
| core/BundledSchemasTest.kt | 3 | Stage 7（出厂数据随包校验）| ⬜ |
| core/CoreGuardTest.kt | 3 | tests/host/core/CoreGuard.test.ts · 3 例 | ✅ |
| core/FactoryConfigSyncTest.kt | 3 | Stage 7（出厂配置与核心同步校验）| ⬜ |
| core/HiddenSchemasTest.kt | 5 | tests/host/core/HiddenSchemas.test.ts · 5 例 | ✅ |
| core/KeyDropStatsTest.kt | 5 | tests/host/core/KeyDropStats.test.ts · 5 例 | ✅ |
| core/LearningPolicyTest.kt | 3 | tests/host/core/LearningPolicy.test.ts · 3 例 | ✅ |
| core/LegacyUserDataMigrationTest.kt | 4 | 安卓旧版用户目录迁移；鸿蒙无历史数据 | ⛔ |
| core/LogLevelTest.kt | 5 | tests/host/core/LogLevel.test.ts · 5 例 | ✅ |
| core/MobileDirMigrationTest.kt | 4 | 安卓 keyboard/ → mobile/ 迁移；鸿蒙直接用 mobile/ | ⛔ |
| core/UiTraceTest.kt | 4 | Stage 7（诊断）| ⬜ |
| core/UserConfigTest.kt | 4 | tests/host/core/UserConfig.test.ts · 5 例 | ✅ |
| keyboard/BackspaceGestureMachineTest.kt | 36 | tests/host/keyboard/BackspaceGestureMachine.test.ts · 36 例 | ✅ |
| keyboard/CandidateTextTest.kt | 5 | tests/host/keyboard/CandidateText.test.ts · 5 例 | ✅ |
| keyboard/HardwareKeysTest.kt | 6 | tests/host/keyboard/HardwareKeys.test.ts · 6 例 | ✅ |
| keyboard/IconOverlayStampTest.kt | 6 | tests/host/keyboard/IconOverlayStamp.test.ts · 6 例 | ✅ |
| keyboard/InputRootViewDiagnosticsTest.kt | 4 | 安卓窗口 insets 诊断；鸿蒙面板由系统定位，评估后定 | ⬜ |
| keyboard/InputRootViewInsetsTest.kt | 10 | 安卓导航条/挖孔避让；见平台差异 nav_avoid | ⬜ |
| keyboard/KeyHapticsTest.kt | 2 | tests/host/keyboard/KeyHaptics.test.ts · 2 例 | ✅ |
| keyboard/keymap/KeymapMergeTest.kt | 15 | tests/host/keyboard/keymap/KeymapMerge.test.ts · 15 例 | ✅ |
| keyboard/keymap/KeymapParserTest.kt | 13 | tests/host/keyboard/keymap/KeymapParser.test.ts · 13 例 | ✅ |
| keyboard/keymap/KeymapPresetsTest.kt | 8 | tests/host/keyboard/keymap/KeymapPresets.test.ts · 7 例，跳过 1 | 🚧 |
| keyboard/keymap/KeymapWriterTest.kt | 4 | tests/host/keyboard/keymap/KeymapWriter.test.ts · 6 例 | ✅ |
| keyboard/keymap/KeyTemplateTest.kt | 4 | tests/host/keyboard/keymap/KeyTemplate.test.ts · 7 例 | ✅ |
| keyboard/LayoutParserTest.kt | 21 | tests/host/keyboard/LayoutParser.test.ts · 21 例 | ✅ |
| keyboard/LayoutRepositoryTest.kt | 3 | tests/host/keyboard/LayoutRepository.test.ts · 3 例 | ✅ |
| keyboard/LayoutTweaksTest.kt | 6 | tests/host/keyboard/LayoutTweaks.test.ts · 6 例 | ✅ |
| keyboard/NumberSideSymbolsTest.kt | 18 | tests/host/keyboard/NumberSideSymbols.test.ts · 18 例 | ✅ |
| keyboard/OneHandStripTest.kt | 2 | tests/host/keyboard/OneHandStrip.test.ts · 2 例 | ✅ |
| keyboard/SvgIconParserTest.kt | 6 | tests/host/keyboard/SvgIconParser.test.ts · 6 例 | ✅ |
| keyboard/SymbolActionTest.kt | 4 | tests/host/keyboard/SymbolAction.test.ts · 4 例 | ✅ |
| keyboard/T9AvailabilityTest.kt | 5 | tests/host/keyboard/T9Availability.test.ts · 5 例 | ✅ |
| keyboard/T9LongPressTest.kt | 3 | tests/host/keyboard/T9LongPress.test.ts · 3 例 | ✅ |
| keyboard/T9SideSymbolsTest.kt | 4 | tests/host/keyboard/T9SideSymbols.test.ts · 4 例 | ✅ |
| keyboard/TapHitTest.kt | 8 | tests/host/keyboard/TapHit.test.ts · 8 例 | ✅ |
| keyboard/ToolbarItemTest.kt | 4 | tests/host/keyboard/ToolbarItem.test.ts · 4 例 | ✅ |
| keyboard/ToolbarPinEditTest.kt | 12 | tests/host/keyboard/ToolbarPinEdit.test.ts · 12 例 | ✅ |
| panels/KeyboardChoicesTest.kt | 16 | tests/host/panels/KeyboardChoices.test.ts · 16 例 | ✅ |
| panels/QuickPanelTileTest.kt | 3 | tests/host/panels/QuickPanelTile.test.ts · 3 例 | ✅ |
| panels/SymbolPagesTest.kt | 3 | tests/host/panels/SymbolPages.test.ts · 6 例 | ✅ |
| service/AssocHoldTest.kt | 3 | tests/host/service/AssocHold.test.ts · 3 例 | ✅ |
| service/DeleteUndoTest.kt | 29 | tests/host/service/DeleteUndo.test.ts · 29 例 | ✅ |
| service/SchemaSubtypesTest.kt | 3 | tests/host/service/SchemaSubtypes.test.ts · 3 例 | ✅ |
| settings/ConfigSnapshotTest.kt | 2 | tests/host/settings/ConfigSnapshot.test.ts · 2 例 | ✅ |
| settings/DiagnosticsTest.kt | 11 | tests/host/settings/Diagnostics.test.ts · 9 例，跳过 2 | 🚧 |
| settings/DictBackupTest.kt | 5 | tests/host/settings/DictBackup.test.ts · 5 例 | ✅ |
| settings/DictStatsFormatTest.kt | 8 | tests/host/settings/DictStatsFormat.test.ts · 8 例 | ✅ |
| settings/GeometrySectionTest.kt | 2 | tests/host/settings/GeometrySection.test.ts · 2 例 | ✅ |
| settings/ImeSetupTest.kt | 2 | tests/host/settings/ImeSetup.test.ts · 2 例 | ✅ |
| settings/KeymapEditModelTest.kt | 6 | tests/host/settings/KeymapEditModel.test.ts · 6 例 | ✅ |
| settings/MoreSettingsTest.kt | 4 | tests/host/settings/MoreSettings.test.ts · 4 例 | ✅ |
| settings/NoticesTest.kt | 4 | tests/host/settings/Notices.test.ts · 5 例 | ✅ |
| settings/OAuthCallbackGateTest.kt | 6 | tests/host/settings/sync/OAuthCallbackGate.test.ts · 7 例 | ✅ |
| settings/PrivacyPolicyTest.kt | 2 | tests/host/settings/PrivacyPolicy.test.ts · 2 例 | ✅ |
| settings/QuickSourcesTest.kt | 10 | tests/host/settings/QuickSources.test.ts · 10 例 | ✅ |
| settings/RawConfigValueTest.kt | 2 | tests/host/settings/RawConfigValue.test.ts · 2 例 | ✅ |
| settings/SchemaDetailTest.kt | 5 | tests/host/settings/SchemaDetail.test.ts · 5 例 | ✅ |
| settings/SchemaListTest.kt | 3 | tests/host/settings/SchemaList.test.ts · 3 例 | ✅ |
| settings/SchemeCopyTest.kt | 6 | tests/host/settings/SchemeCopy.test.ts · 6 例 | ✅ |
| settings/SchemeFormValuesTest.kt | 8 | tests/host/settings/SchemeFormValues.test.ts · 8 例 | ✅ |
| settings/SchemeImportFilesTest.kt | 2 | tests/host/settings/SchemeImportFiles.test.ts · 2 例 | ✅ |
| settings/SchemeImportStateTest.kt | 5 | tests/host/settings/SchemeImportState.test.ts · 5 例 | ✅ |
| settings/SchemeSettingsModelTest.kt | 10 | tests/host/settings/SchemeSettingsModel.test.ts · 10 例 | ✅ |
| settings/SchemesResetTest.kt | 2 | tests/host/settings/SchemesReset.test.ts · 2 例 | ✅ |
| settings/SettingsManifestTest.kt | 28 | tests/host/settings/SettingsManifest.test.ts · 28 例 | ✅ |
| settings/SettingsResetTest.kt | 7 | tests/host/settings/SettingsReset.test.ts · 7 例 | ✅ |
| settings/StatsDevicesTest.kt | 6 | tests/host/settings/StatsDevices.test.ts · 6 例 | ✅ |
| settings/SyncModelTest.kt | 107 | tests/host/settings/sync/SyncModel.test.ts · 122 例 | ✅ |
| settings/UpdateAutoTest.kt | 4 | tests/host/settings/UpdateAuto.test.ts · 6 例 | ✅ |
| settings/UpdateCheckTest.kt | 12 | tests/host/settings/UpdateCheck.test.ts · 13 例 | ✅ |
| skin/BuiltinSkinsTest.kt | 9 | tests/host/skin/BuiltinSkins.test.ts · 9 例 | ✅ |
| skin/GeometryAdjustTest.kt | 10 | tests/host/skin/GeometryAdjust.test.ts · 11 例 | ✅ |
| skin/SkinParserTest.kt | 18 | tests/host/skin/SkinParser.test.ts · 19 例 | ✅ |
| skin/SkinRuntimeGoldenTest.kt | 5 | tests/host/skin/SkinRuntimeGolden.test.ts · 5 例 | ✅ |
| skin/SkinSlotsTest.kt | 9 | tests/host/skin/SkinSlots.test.ts · 9 例，跳过 1 | 🚧 |
| core/ClipEntriesTest.kt | 11 | tests/host/core/ClipEntries.test.ts · 11 例 | ✅ |
| core/ClipGateTest.kt | 56 | tests/host/core/ClipGate.test.ts · 56 例 | ✅ |
| core/ClipImagesTest.kt | 19 | tests/host/core/ClipImages.test.ts · 22 例 | ✅ |
| core/NotifyGateTest.kt | 7 | tests/host/core/NotifyGate.test.ts · 5 例；安卓 13 以下、应用级总开关两例无对应 | ✅ |
| core/ReceiveStoreTest.kt | 7 | tests/host/core/ReceiveStore.test.ts · 8 例 | ✅ |
| core/TransferBoardTest.kt | 8 | tests/host/core/TransferBoard.test.ts · 10 例 | ✅ |
| core/TransferMenuTest.kt | 9 | tests/host/core/TransferMenu.test.ts · 8 例；打开所在目录一例无对应 | ✅ |
| core/TransferPolicyTest.kt | 11 | tests/host/core/TransferPolicy.test.ts · 4 例；前台服务启停 8 例无对应（鸿蒙没有前台服务） | ✅ |
| core/TransferTempTest.kt | 2 | tests/host/core/TransferTemp.test.ts · 2 例 | ✅ |
| core/ReceiveOpenTest.kt | 12 | 鸿蒙没有「点通知打开」的选择，见平台差异 | ⛔ |
| core/TransferFeatureTest.kt | 3 | 鸿蒙不能运行时停用分享入口，见平台差异 | ⛔ |
| core/TransferManifestTest.kt | 5 | 安卓清单与渠道的核对，鸿蒙无对应物 | ⛔ |
| settings/PeerStateTest.kt | 3 | tests/host/settings/PeerState.test.ts · 3 例 | ✅ |
| settings/ClipSyncModelTest.kt | 33 | tests/host/settings/sync/ClipSyncModel.test.ts · 33 例 | ✅ |
| settings/ShareInputTest.kt | 29 | tests/host/settings/sync/ShareInput.test.ts · 34 例 | ✅ |
| settings/SyncKeyModelTest.kt | 13 | tests/host/settings/sync/SyncKeyModel.test.ts · 13 例 | ✅ |

## 端到端用例对照（emu-test，同编号）

**2026-12-11 全量（手机模拟器，鸿蒙 90d768e）**：PASS 308、SKIP 8、失败 3——[52]「关自动空格」两项（实得多一个空格）、
[75]「123 → 九宫数字层」一项。单独重跑 `--only 52,75`、连同前组 `--only 50,51,52` 均全过，复现不出，记为全量连跑时的偶发
（疑似改键盘配置后重读的时机）；再出现时优先查 kb_cmd 之后键盘是否已重读配置。

鸿蒙列按 2026-12-06 在 DevEco 模拟器（API 26）上实跑 `scripts/emu-test.sh` 的结果填写（首轮失败分组修复后重跑；SKIP 补齐轮的全量一次 1 小时 48 分，其中失败的分组单独重跑后以重跑为准，备注写根因与修法）（用法、手势能力、鸿蒙特有的坑见 [e2e.md](e2e.md)）：
✅ 全过　❌ 有失败（备注写现象与疑似位置）　⛔ 平台不适用　⬜ 暂未覆盖（备注写原因：多数是设置页 e2e 未移植、
或需写核心配置 / 面板坐标未标定）。「安卓脚本」列是安卓侧用例所在文件。

| # | 用例 | 安卓脚本 | 鸿蒙 | 备注 |
| --- | --- | --- | --- | --- |
| 0 | 前置：确保中文方案 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 1 | 五笔组合上屏：aa + 空格 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 2 | 连续两轮组合（候选每轮都要出） | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 3 | 空缓冲功能键 | emu-test.sh | ✅ | emu-test 通过（2 项） |
| 4 | 中文标点 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 5 | 候选点选 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 6 | 组合中退格删码 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 7 | 系统短语（命令直通车） | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 8 | 条区总高恒定（编码栏出现不顶高键盘） | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 9 | 快捷面板往返 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 10 | 首键延迟（词库预热） | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 11 | 中英切换键 | emu-test.sh | ✅ | emu-test 通过（4 项） |
| 12 | 快速点击的按下反馈 | emu-test.sh | ⬜ | 未覆盖：安卓靠 KeyboardView 绘制帧自检日志（WindKeyboard「一帧未绘制」）；鸿蒙键盘是 ArkUI Canvas，按下态随触摸事件立即重绘，没有对应的帧自检日志 |
| 13 | 候选栏滚动后可选中第 10 个以后的候选 | emu-test.sh | ✅ | emu-test 通过（2 项） |
| 14 | 跑完不改变活跃方案 | emu-test.sh | ✅ | emu-test 通过（2 项）。收尾另清 keyboard.toml 与 skin_prefs.toml 残留（读回为空） |
| 15 | 收起键盘后组合态不残留 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 16 | 点编辑框移动光标后组合态不残留 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 17 | 编辑面板：选择 + 方向键 + 剪切 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 18 | 有编码时滑退格清编码，不动正文 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 19 | 有编码时回车上屏编码原文 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 20 | 第 2 行缩进的半键空白归最近的键 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 21 | 长按字母出大写 | emu-test.sh | ✅ | 修复后通过（1 项）。气泡选大写 = Shift+小写，中文方案下进临时英文（同安卓 v0.5.3 起的 shift_behavior=temp_english），断言改为「空格上屏 E」；安卓脚本同条断言写于此前（直出大写），已过时。原失败的根因是组合态在宿主清空后残留：编码不在宿主里、文本与光标都没变，selectionChange / textChange 都不来——现把「键盘已显示时又来 keyboardShow」（= 点了输入框，安卓 onViewClicked）当作作废组合的信号 |
| 21b | 长按字母不动抬手出符号；右移选小写 | emu-test.sh | ✅ | 修复后通过（3 项）。根因：OP_MOVE_CURSOR 按「上屏后立刻读的光标」设绝对选区，读到的是上屏前的位置；EditorBridge.moveCursor 改用方向键相对移动 |
| 21c | 边缘键 q / p 长按气泡被屏幕夹住，三个选项仍都够得着 | emu-test.sh | ✅ | 修复后通过（6 项）。同 [21]（大写进临时英文，断言补空格；清空后组合残留已修） |
| 21d | 单次 Shift 下长按气泡选符号：选完复位，下一字母不再大写 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 21e | 字母层默认符号（小米输入法）：中文 h“ j” m、，英文 h' j& m/ | emu-test.sh | ✅ | 修复后通过（11 项）。配对引号光标同 [21b] |
| 22 | 有编码时切中英先上屏字母原文 | emu-test.sh | ✅ | 修复后通过（2 项）。[21] 的组合残留已修 |
| 23 | 123 层：中文模式下的半角句点与中文句号 | emu-test.sh | ✅ | emu-test 通过（2 项） |
| 24 | 九宫格数字键盘 | emu-test.sh | ✅ | emu-test 通过（2 项） |
| 25 | 分类符号页：锁定后选符号上屏并停在本页、退格、返回 | emu-test.sh | ✅ | emu-test 通过（3 项） |
| 26 | 符号页：最近用过的放条区（重启后保留），常用格子不重复；点条区的符号也自动退回 | emu-test.sh | ✅ | 修复后通过（2 项）。根因：最近符号以 U+0001 分隔存进 preferences，进程内读得回、重启后整条丢失（只有一个符号、不含分隔符时留得住）。PrefsRecent 落盘前转成 JSON 字面量（core/RecentStore encodePrefsText），并改 flushSync |
| 27 | 英文补全：点候选上屏补全词并自动加空格 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 28 | 英文句首自动大写 | emu-test.sh | ✅ | 修复后通过（1 项）。宿主 sentence 框加 autoCapitalizationMode(SENTENCES)（ArkUI API 20），输入法经 EditorAttribute.capitalizeMode 判句首 |
| 29 | 密码框不自动大写、不补全 | emu-test.sh | ⛔ | 平台差异：鸿蒙密码框（InputType.Password）由系统安全键盘接管，第三方输入法收不到 inputStart（实测 hilog 只有 com.huawei.hmos.inputmethod，截屏全黑），直输分支在鸿蒙上测不到；用例改 SKIP |
| 31 | 上屏后联想：学会「我们 → 一直」后点联想首位 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 32 | 联想态按空格出空格 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 33 | 联想态按退格直接删字、回车直接换行（移动端不让联想拦正事） | emu-test.sh | ✅ | emu-test 通过（2 项） |
| 33b | 英文下数字进编码栏（mp3、win10），中文下仍是首选上屏 + 数字 | emu-test.sh | ✅ | emu-test 通过（3 项） |
| 34 | 收起键盘后联想不残留 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 35 | 简入繁出：开启后「我们」上屏为「我們」 | emu-test.sh | ✅ | emu-test 通过（1 项）。cfg:input.s2t.enabled=true 经 InputDev 命令通道写核心配置（含 ReloadConfig），跑完写回 false |
| 36 | 候选长按：提示卡 →「更多操作」→ 置顶第三个候选，再恢复默认 | emu-test.sh | ✅ | emu-test 通过（4 项）。长按候选的提示卡与「更多操作 ›」菜单格是 Text 节点，按文字点（置顶 / 恢复默认） |
| 37 | 逗号、句号各占一键；五笔 emoj 出表情 | emu-test.sh | ✅ | emu-test 通过（2 项） |
| 38 | 设置页层级：首页 → 方案 → 五笔 → 上屏 → 返回；词库 → 我的词条、词库统计；联想学习数据 | emu-test.sh | ✅ | emu-test 通过（10 项）。设置页是 ArkUI 原生控件，settings_start 直达 + 按文字 / id 点；联想输入在输入页下方，要翻屏找 |
| 39 | 长按中英键竖排菜单：上滑选全拼打 ni，再选回五笔；不滑就松手什么都不做 | emu-test.sh | ✅ | emu-test 通过（7 项）。先长按中英键读键盘打的 WindMenu 日志（标签@行中线 y），再 drag 滑到该项；九宫格开关经 kbs:ui.android.t9:disabled_schemas 写 |
| 40 | 开着「编码也显示在输入框里」：上屏后输入框不留占位符 | emu-test.sh | ✅ | setPreviewTextSync 的 range 是「替换哪段」：传 {-1,-1} 整体替换预览区；上屏前先清空预览再 finishPreview（否则预览里的编码被固定进框）。宿主 InputDev 按安卓口径把 onChange 的预览文本拼回去记日志 |
| 41 | 首次使用：第一次弹键盘先出方案卡片，选完不再出 | emu-test.sh | ⬜ | 未覆盖：需要清「已弹过」偏好，输入法沙箱读写不了 |
| 42 | 无障碍：键与候选是读屏看得见、可按的虚拟节点 | emu-test.sh | ⬜ | 未覆盖：鸿蒙键盘 / 候选是 Canvas 自绘，dumpLayout 里只有容器、看不到键与候选节点：安卓的虚拟节点（AccessibilityDelegate）尚未移植 |
| 43 | 单手模式：快捷面板开、收窄后照常打字、换边、退出 | emu-test.sh | ✅ | emu-test 通过（4 项）。快捷面板「单手」后面板与键盘收窄、让出左侧「换边 / 退出单手」条（Text 节点），键位靠节点宽度 / 左边距判断；单手开着时面板返回钮右移，按条宽换算 |
| 44 | 物理键盘：按键进引擎、快捷键放行、只露条区 | emu-test.sh | ✅ | 修复后通过（2 项）。根因：uitest 注入的按键事件 unicodeChar = 0，HardwareKeys 按字符映射全落空、交回宿主；现按美式布局从键码推字符（HardwareKeys.usLayoutChar）。Shift+字母同 [21] 进临时英文，断言补空格。「只露条区」未测 |
| 45 | 软键盘数字不选候选、工具栏常驻按钮 | emu-test.sh | ✅ | emu-test 通过（2 项） |
| 46 | 命令短语：打开出厂关闭的时间戳 tmts，打出来，再恢复默认 | emu-test.sh | ✅ | emu-test 通过（2 项）。命令短语页的开关行 id 为 phraseToggle:<编码>（tmts），系统短语 88 条要翻 20 多屏 |
| 47 | 拼音首单元读法：xian 展开后左栏点 xi，候选换成 xi'an 的（西安） | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 47 | 横屏：键盘铺满整宽（挖孔在侧边）、输入框不被挤出屏外、照常打字 | emu-test.sh | ✅ | emu-test 通过（3 项） |
| 48 | 退格上滑正上方删光标前，编辑面板撤销找回、重做再删 | emu-test.sh | ✅ | 删光标前通过（1 项）；撤销 / 重做 SKIP——平台差异：InputClient 不能向宿主发按键，ExtendAction 公开值只有全选 / 剪切 / 复制 / 粘贴（0、3、4、5），实测硬发 1、2 宿主无反应 |
| 48a | 退格上滑正上方：只删光标前，光标后的内容保留 | emu-test.sh | ✅ | emu-test 通过（2 项） |
| 48b | 退格上滑后左移：清空整个输入框 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 48c | 退格上滑未过阈值抬手 = 反悔，不删 | emu-test.sh | ✅ | emu-test 通过（1 项） |
| 48d | 左滑扩选后滑回起点，不抬手一气呵成上滑删光标前 | emu-test.sh | ⬜ | 未覆盖：做不出。uitest 只有单段直线手势；uinput 没有触摸屏选项（-K / -M / -P / -S），手写笔 -S 的每个 -m 都是自成一次的「按下 → 移动 → 抬起」（实测路径 (0,0)→(-40,0)→(0,0) 抬手，第一段就已把选区删掉），无法拼成不抬手的多段触摸 |
| 48e | 左滑扩选抬手删选区；符号页退格同样支持上滑 | emu-test.sh | ✅ | emu-test 通过（2 项） |
| 49 | 智能联想：前缀词只显示补出的一截、出下一词；可开「空格选首个联想」 | emu-test.sh | ✅ | emu-test 通过（4 项）。候选条文字读 dumpLayout 的候选节点；cfg:mobile.association.space_commits=true 写核心配置，跑完写回 false |
| 50 | 联想看光标前文：逐字上屏「今」「天」，下一词按「今天」接 | emu-test.sh | ✅ | emu-test 通过（2 项） |
| 51 | 英文标签改成 A：中英键、英文补空格、联想态回车照常（判据是引擎的 latin_input，不是标签文字） | emu-test.sh | ✅ | emu-test 通过（4 项）。cfgs:ui.labels.english=<b64> 写 [ui.labels]，跑完写回「英」 |
| 52 | 按键语义归核心：关自动空格、挪光标后句点、物理键数字选词、联想态上滑数字 | emu-test.sh | ✅ | emu-test 通过（6 项）。kb:auto_space=false 写键盘配置；物理键数字用键码 2001 |
| 53 | 英文组码时点符号页符号、九宫格数字：选词后不多补空格（commitDirect 不补） | emu-test.sh | ✅ | emu-test 通过（2 项） |
| 53b | 文件关联的 intent-filter 匹配：.wpkg / zip 的 VIEW 与 SEND 都能解析到导入 Activity | schema-import.sh | ⬜ | 平台差异：鸿蒙没有方案包的文件关联入口——module.json5 的 skills 只声明桌面入口与 com.windinput.ime scheme（授权回跳），没有 .wpkg / zip 的 viewData；导入只走设置页的文件选择器，由 [54]–[57] 覆盖 |
| 54 | 导入方案：98 五笔（文件关联入口）预览 → 导入 → 可启用 → 删除 | schema-import.sh | ✅ | emu-test 通过。包放到 /storage/media/100/local/files/Docs/Download（scp + hdc file send），设置 → 方案 → 高级 → 导入方案 → 系统文件选择器「浏览 → 我的手机 → Download」点文件名即选中。98 五笔导入在模拟器上要约 130 秒（界面只显示「正在导入…」） |
| 55 | 导入方案：覆盖自带方案要二次确认、列表与显示名随之更新，「恢复自带版本」回到自带名 | schema-import.sh | ✅ | emu-test 通过。用例里「二次确认前未落盘」改成取消后回宿主页读文件（设置页里读不了沙箱），再重走一遍到确认覆盖 |
| 56 | 导入方案：覆盖被自带混输引用的自带方案（pinyin）并遮住自带词库，可恢复 | schema-import.sh | ✅ | 先前的 FAIL 是测试工具误判：read_file 经 hilog 读回，单行约 4KB，6.7KB 的 pinyin.schema.toml 被截断成空、当成「已删」；判存在改用 fstat（只回状态）。核心行为本就正确（rust tests/scheme_import.rs deleting_user_mix_keeps_user_override_of_member） |
| 57 | 导入方案：非方案包 zip 如实报失败 | schema-import.sh | ✅ | emu-test 通过（2 项） |
| 58 | 方案设置页：方案列表每行有齿轮，分组按方案类型列出，返回回到列表 | schema-settings.sh | ✅ | emu-test 通过（10 项） |
| 59 | 方案设置页：五笔改成英文标点，切走再切回后逗号出半角；选回「跟随全局」后恢复 | schema-settings.sh | ✅ | emu-test 通过（5 项）。覆盖文件 user/schema_overrides/wubi86.toml 经 RPC 读；设置页里读不了沙箱，每次读都回宿主页（back_to_pad） |
| 60 | 方案设置页：五笔改「全码唯一自动上屏」，打 wynb 立即生效；拨回默认后恢复 | schema-settings.sh | ✅ | emu-test 通过（4 项） |
| 61 | 方案设置页：标题栏恢复默认——分组页只清本组，第一屏清整个方案，扩展词库开关不受影响 | schema-settings.sh | ✅ | emu-test 通过（7 项） |
| 62 | 编辑工具栏：预览按顺序显示、拖动换位（往后、往前） | toolbar-edit.sh | ✅ | emu-test 通过（3 项）。预览槽 / ⊖ 徽章 / 网格 ＋ ✓ 徽章没有文字描述，按版面关系换算坐标；读配置会收键盘（命令通道要占宿主框），每次读完重进编辑态 |
| 63 | 编辑工具栏：⊖ 移除、＋ 加入（排到末尾） | toolbar-edit.sh | ✅ | emu-test 通过（2 项） |
| 64 | 编辑工具栏：满 5 个拒绝再加；完成后工具栏照新顺序摆 | toolbar-edit.sh | ✅ | emu-test 通过（2 项）。「提示最多 5 个」是 toast，dumpLayout 里没有，这一条不测，只测第 6 个没加进去 |
| 65 | 数字键盘符号：设置页删除、拖动排序，键盘左列跟着变 | numpad-side.sh | ✅ | emu-test 通过（6 项） |
| 66 | 数字键盘符号：添加（重复拒绝、排到末尾）；恢复默认弹框确认 | numpad-side.sh | ✅ | emu-test 通过。重复添加的拒绝提示读 dumpLayout 的提示文字 |
| 67 | 键盘左列：惯性滑到底露出「自定义」，点开直达设置页 | numpad-side.sh | ✅ | emu-test 通过（4 项） |
| 68 | 退格下滑恢复：两次按压删的两个字一次恢复，恢复后不能再恢复 | backspace-undo.sh | ✅ | emu-test 通过（4 项） |
| 68a | 清空后下滑恢复，光标回到原位 | backspace-undo.sh | ✅ | 修复后通过（4 项）。根因：清空 / 删光标前 / 扩选删的恢复点取「删完立刻读的光标」，那是删前的位置，删除自己的光标回报一到记录就被作废；改按删前选区推算（service/EditorText anchorAfterDelete） |
| 68b | 删后打字再下滑：不恢复 | backspace-undo.sh | ✅ | emu-test 通过（3 项） |
| 68c | 下滑未过阈值 = 反悔；扩选删、删光标前也能恢复 | backspace-undo.sh | ✅ | 修复后通过（7 项）。同 [68a] |
| 68d | 符号页（面板）退格同样支持下滑恢复 | backspace-undo.sh | ✅ | emu-test 通过（3 项） |
| 69 | 键盘选择：工具栏出厂常驻「键盘」排第一，打开后列出方案、清风英文、英文直输、键盘管理，五笔高亮 | keyboard-select.sh | ✅ | emu-test 通过（4 项）。当前方案高亮靠格子底色（ui_bg）区分 |
| 70 | 键盘选择：点「全键盘拼音」切到拼音并回到键盘，再点「五笔键盘」切回 | keyboard-select.sh | ✅ | emu-test 通过（3 项） |
| 71 | 键盘选择：点「英文直输」字母直出、无候选，切回五笔 | keyboard-select.sh | ✅ | emu-test 通过（3 项） |
| 72 | 键盘选择：点「清风英文」进英文方案出补全候选，中英键切回五笔 | keyboard-select.sh | ✅ | emu-test 通过（4 项） |
| 73 | 键盘选择：「键盘管理」打开设置的方案页 | keyboard-select.sh | ✅ | emu-test 通过（1 项，单独跑）。宿主页就是设置 App 进程、不能换页，改看输入法发出的直达请求日志（onNewWant settings_page=schema）；整轮里这一条出现过一次失败、单独重跑通过，原因未查清 |
| 74 | 快捷面板：顶上不再有方案行，「键盘」格打开键盘选择，「设置」在最后一格 | keyboard-select.sh | ✅ | emu-test 通过（3 项） |
| 75 | 「123」默认先进九宫数字（不设 number_page 时） | keyboard-select.sh | ✅ | emu-test 通过（1 项） |
| 76 | 关于：隐私政策页可打开，写明不联网与数据删除方式 | release-prep.sh | ✅ | emu-test 通过（2 项）。鸿蒙隐私政策页没有「启用时的系统提示」一段，改断言「网络权限可随时收回」 |
| 77 | 关于：分享诊断信息弹出系统分享面板 | release-prep.sh | ✅ | emu-test 通过（1 项）。平台差异：鸿蒙的「诊断包」是导出 zip，弹的是系统文件选择器（保存位置），不是分享面板；断言改成选择器出现 |
| 78 | 高级：恢复键盘设置清掉 ui.android.*（弹框确认），词库与输入设置不动 | release-prep.sh | ✅ | emu-test 通过（1 项）。设置页的确认框是 AlertDialog，按文字点「恢复」 |
| 79 | 系统输入法子类型：标签是方案名，当前子类型随方案切换 | release-prep.sh | ⛔ | 鸿蒙子类型只能在 input_method_config.json 里静态声明，不能按方案动态注册（见 hub-port-status），平台不适用 |
| 80 | 快捷输入：已有重复上屏候选时，上滑数字进缓冲，算式空格上屏结果 | quick-input.sh | ✅ | emu-test 通过（3 项） |
| 81 | 快捷输入：从工具栏进入，已有重复候选时上滑数字同样进缓冲 | quick-input.sh | ✅ | emu-test 通过（2 项） |
| 82 | 普通五笔组码时上滑数字：首选上屏再接数字（不选词） | quick-input.sh | ✅ | emu-test 通过（2 项） |
| 83 | 快捷输入：九宫数字页打 12+3 进缓冲（不顶重复候选上屏），空格上屏 15 | quick-input.sh | ✅ | emu-test 通过（3 项） |
| 84 | 快捷输入：全键盘 123 层打 12-3.5（半角句点是原样上屏键）进缓冲，空格上屏 8.5 | quick-input.sh | ✅ | emu-test 通过（2 项） |
| 85 | 无编码时九宫数字、句点、左列符号照旧原样上屏（中文模式句点不变「。」） | quick-input.sh | ✅ | emu-test 通过（1 项） |
| 86 | 五笔组码时九宫数字：首选上屏再接数字（不选词） | quick-input.sh | ✅ | emu-test 通过（1 项） |
| 87 | 设置「输入 → 快捷输入 → 小数保留位数」拖到 2：快捷输入里 1/3 上屏 0.33 | quick-input.sh | ✅ | emu-test 通过（2 项）。滑块是 ArkUI Slider（dump 里带当前值），swipe 拖到 2/6 处；跑完拖回 6 |
| 88 | 快捷候选来源：把「英文」拖到「拼音」之前，快捷输入 man 空格上屏英文 | quick-input.sh | ✅ | emu-test 通过（3 项）。来源行右端的「≡」手柄 id 为 quickHandle:<来源>，drag 拖动 |
| 89 | 快捷候选来源：关掉「英文」后快捷输入里不再出英文候选 | quick-input.sh | ✅ | emu-test 通过（2 项） |
| 90 | 快捷候选来源：恢复默认（弹框确认）回到出厂来源与顺序 | quick-input.sh | ✅ | emu-test 通过（1 项） |
| 91 | 快捷候选来源：打开「快捷输入历史」才出现「历史条数上限」 | quick-input.sh | ✅ | emu-test 通过（2 项） |
| 92 | 联想：手指按在候选条上滑动超过 5 秒不收，松手后重新计时再收 | assoc-hold.sh | ✅ | emu-test 通过（4 项）。uitest swipe 速度下限 200px/s，1100px 横滑约 8 秒；在后台跑这条 hdc，期间读候选条 |
| 93 | 联想：长按候选弹出提示卡，卡开着超过 5 秒联想不收；收起卡片后重新计时再收 | assoc-hold.sh | ✅ | emu-test 通过（4 项） |
| 94 | 组码中上滑 / 123 层打 -：首选上屏再接 -，不进编码、不翻页 | touch-minus.sh | ✅ | emu-test 通过（3 项） |
| 95 | 键位覆盖：z 上滑《、c 下滑——、x 下滑全选 | keymap-gestures.sh | ✅ | emu-test 通过（3 项）。f64:mobile/keymap.toml=<base64> 经命令通道写键位文件，重起输入法重读 |
| 96 | 键位覆盖：z 上滑模板 {date} | keymap-gestures.sh | ✅ | emu-test 通过（1 项） |
| 97 | 有编码时空格上滑选第二候选、中英键上滑选第三候选 | keymap-gestures.sh | ✅ | emu-test 通过（4 项） |
