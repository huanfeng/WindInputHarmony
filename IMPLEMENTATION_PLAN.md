# 鸿蒙移植实施计划

首轮（Stage 0–3）：可用的拼音 / 五笔键盘。第二轮（Stage 4–9）：完整移植安卓版全部功能，
两端行为一致；逐项对照见 [docs/parity.md](docs/parity.md)。

## Stage 0: 仓库骨架
**Goal**: 文档、许可、协作约定、私有 GitHub 仓库
**Success Criteria**: `huanfeng/WindInputHarmony` 私有仓可见，README/AGENTS/架构文档到位
**Status**: Complete

## Stage 1: Rust 绑定层 wind-harmony
**Goal**: napi-ohos 投影 wind-mobile 的 `WindCore`（按键、候选、命令、方案、配置读写）
**Success Criteria**: host 上 `cargo test -p wind-harmony` 通过（按键流：五笔/拼音出候选、空格上屏、退格、切方案）；
`scripts/build-rust.sh` 交叉编译出 arm64 / x86_64 的 `libwind_harmony.so`
**Tests**: 从安卓 `key_flow.rs` 移植核心用例
**Status**: Complete（host 单测 10/10；arm64 / x86_64 交叉编译通过，设备上的 napi 调用待 Stage 2 验证）

## Stage 2: 鸿蒙工程骨架 + 输入法扩展
**Goal**: hvigor 工程（AppScope + entry），`InputMethodExtensionAbility` 能被系统列为输入法、弹出面板；
设置入口页引导启用
**Success Criteria**: `hvigorw assembleHap` 成功；模拟器上能切到清风、点键英文直出
**Status**: Complete（公开测试密钥签名的 HAP 在 DevEco 模拟器上安装、启用、弹出面板）

## Stage 3: 接入核心
**Goal**: rawfile 数据拷出、`WindCore` 构造、按键 → `press` → 执行 `EditOp`、候选回调 → 候选栏
**Success Criteria**: 模拟器上拼音 / 五笔打出中文，空格上屏、选候选、退格清编码
**Status**: Complete（模拟器走查：全拼 nihao→你好、五笔 wqiy→你、方案循环切换、中英切换、数字层、退格清编码）

## Stage 4: 地基——绑定对等、会话层、配置与测试设施
**Goal**: 绑定层覆盖 wind-android 全部导出；ArkTS 会话层复刻 DeferredSession 语义；数据目录与 keyboard.toml 同安卓；
host 上能跑 ArkTS 纯逻辑单测；鸿蒙版 emu-test 骨架
**Success Criteria**:
- `cargo test -p wind-harmony` 含 wind-android/tests 全部移植用例且通过；新增 `tomlToJson` / `jsonToToml`
- 核心在后台构造（不阻塞面板首帧）；未就绪按键直通、忙时切方案排队、补设项生效、核心异常兜底并提示一次
- `userRoot/mobile/keyboard.toml` 读写 `ui.android.*`，键名与默认值同安卓
- `pnpm test`（vitest）能跑 `.ets` 纯逻辑模块；`scripts/emu-test.sh` 能按编号跑用例 [1]–[6]
**Status**: Complete（纯逻辑全部移植：62 个安卓单测文件对应 vitest，834 例；DeferredSession 已接入中枢）

## Stage 5: 键盘本体
**Goal**: Canvas 自绘键盘（同安卓 KeyboardView 的命中、手势、rollover），TOML 布局三级解析与底行改写，
keymap 覆盖，退格手势与删除撤销，九宫格，数字键盘左列，单手，振动/按键音/预览，皮肤运行时
**Success Criteria**: parity.md K1–K9、I2–I5 行 ✅；对应安卓单测（BackspaceGestureMachine、LayoutParser、LayoutTweaks、
Keymap*、NumberSideSymbols、T9Availability、TapHit、HardwareKeys、DeleteUndo、Skin*…）在 vitest 下通过；
emu 用例 [1]–[33b]、[39]、[43]–[48e]、[68]–[68d]、[75]、[94]–[97] 通过
**Status**: Complete（Canvas 键区与全部手势、气泡覆盖层、振动；adjustPanelRect 顶部余量实测不拦宿主触摸；按键音为平台差异）

## Stage 6: 条区与面板
**Goal**: 条区三态、候选栏、候选长按提示卡/菜单、工具栏钉项、快捷面板（含编辑）、键盘选择、展开候选、
符号页、表情、剪贴板（存储 + 建议）、文本编辑面板
**Success Criteria**: parity.md B1–B4、P1–P7 行 ✅；emu 用例 [9]、[13]、[17]、[25]、[26]、[31]–[37]、[49]–[53]、[62]–[64]、[69]–[74]、[80]–[93] 通过
**Status**: Complete（条区与七个面板接入中枢；e2e 首轮失败项已修或归入平台差异，见 docs/e2e.md、parity.md）

## Stage 7: 设置 App
**Goal**: settings_manifest.toml 驱动的设置页（同文案、同默认、同依赖），方案管理与方案表单、方案包导入、
词库/命令短语/统计、键盘侧专属页、皮肤、关于/隐私/许可/诊断、高级与恢复默认、首页引导与试打页
**Success Criteria**: parity.md S1–S8 行 ✅；SettingsManifest/SchemeFormValues/QuickSources/DictStatsFormat 等单测通过；
emu 用例 [38]、[54]–[61]、[65]–[67]、[76]–[78]、[87]–[91] 通过
**Status**: Complete（RPC 通道与全部设置分区完成；方案导入/复制、词库导出→导入等少数项待 Stage 9 模拟器复验）

## Stage 8: 同步与平台能力
**Goal**: 数据同步全套（官方 / WebDAV / S3、向导、设备、冲突、OAuth 回跳），文件关联导入，备份，更新检查（按发布渠道）
**Success Criteria**: parity.md Y1 与「平台差异决定」全部定案；SyncModel 单测移植通过
**Status**: In Progress（同步界面、OAuth 回跳、剪贴板敏感标记、返回拦截已完成；核心已把鸿蒙报为 harmonyos 并归移动端；待定：
commandAsync 绑定改动审批、发布用 AGC 数据组共享目录申请）

## Stage 9: 全量对照验收
**Goal**: emu-test 全部用例在鸿蒙跑通；parity.md 无 ⬜；文档收尾
**Success Criteria**: `scripts/emu-test.sh` 全绿；parity.md 每行有证据
**Status**: In Progress（补跑跳过的 e2e 组）

## Stage 10: 鸿蒙电脑（2in1）候选窗
**Goal**: 鸿蒙 PC / 二合一接实体键盘时，像电脑版一样在光标旁弹候选窗（同一套主题、同一套排版与绘制），
软键盘只在需要时出现。
**做法**: 候选窗的「数据 → 像素」整条复用电脑版 `wind-scene`（经主题编辑器那条 `wind-scene-wasm::Preview`：
主题文本 + 候选 → RGBA），文字量宽与画字回调宿主画布（ArkTS `OffscreenCanvas`，与编辑器的浏览器 Canvas 同一
接口）。核心侧 `wind-mobile` 加可选 feature 透出它（安卓不开、电脑端不受影响）。面板用 `PanelFlag.FLAG_CANDIDATE`
（显隐由输入法自己管），位置跟 `cursorContextChange` 走。
**分步**:
1. 可行性：wind-mobile feature + 绑定层渲染器 + ArkTS 画布回调，dev 页把默认主题画成 PixelMap（PC 模拟器截图）
2. 输入法接入：2in1 上建候选窗面板，组字 / 候选变化时重画、跟随光标、无组字时隐藏；实体键盘输入时收起软键盘
3. 主题与选项：打包电脑版主题（data/themes），候选窗主题 / 横竖排 / 字号走电脑版同名配置；设置页在 2in1 上露出
4. 鼠标点选候选、翻页按钮（wind-scene 的命中区域）、悬停高亮、右键候选菜单（面板开不了子窗口，菜单画在面板里、面板临时扩大）
5. 工具栏：STATUS_BAR 面板（实测能建、浮在应用窗口上），格与配置同电脑版 ui.toolbar.visible / items，可拖动、位置记偏好
**实测结论**: 同一输入法只能有一个软键盘类面板（另建 FLAG_CANDIDATE 报 code 1）→ 候选窗复用软键盘面板 changeFlag；
ArkUI 菜单在输入法面板里开子窗口被拒；托盘图标无公开接口（不做）。
**Success Criteria**: PC 模拟器上实体键盘打字，光标旁出现与电脑版同主题的候选窗，数字键选词、翻页正常；手机不受影响
**Status**: In Progress（1–5 已在 PC 模拟器验证；剩字体选择、手机端 e2e 回归）
