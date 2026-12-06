# WindInput Harmony 架构设计

> 状态：初稿（2026-12-06）
> 参照：安卓版 [WindInputAndroid/docs/architecture.md](https://github.com/huanfeng/WindInputAndroid/blob/main/docs/architecture.md)。
> 安卓版已论证过的决策（Rust 核心复用、词库 yaml 原文端上编译、配置三端同格式、
> 重编辑功能走 Web 工具站等）本仓**原样继承**，这里只写鸿蒙上不同的部分。

## 0. 总体决策

**Rust 核心复用 + ArkTS 原生壳**，与安卓版同构，只把两头换掉：

| 层 | 安卓版 | 鸿蒙版 |
|---|---|---|
| 宿主框架 | `InputMethodService` | `InputMethodExtensionAbility`（`@kit.IMEKit`） |
| 编辑接口 | `InputConnection` | `InputClient`（`insertText` / `setPreviewText` / `deleteBackward`…） |
| 键盘 UI | 自定义 View + Canvas | ArkUI 声明式组件，挂在 `Panel.setUiContent` 的页面上 |
| 设置 App | Compose + miuix | ArkUI（`EntryAbility` 页面） |
| FFI | UniFFI → Kotlin（JNI） | **napi-ohos** → ArkTS（N-API） |
| 绑定层 crate | `rust/wind-android` | `rust/wind-harmony` |
| 出厂数据 | `assets/data` | `resources/rawfile/data`，首启拷到应用沙箱 |
| ABI | arm64-v8a（+ x86_64 模拟器） | arm64-v8a（真机）+ x86_64（Windows 上的模拟器） |

## 1. 分层

```
┌──────────────────────────────────────────────────┐
│ 设置 App（ArkTS，EntryAbility）                     │
│   方案选择、基础开关 → 用户层 config.toml             │
├──────────────────────────────────────────────────┤
│ IME 层（ArkTS，InputMethodExtensionAbility）         │
│   inputStart/inputStop、InputClient 执行编辑指令、     │
│   EditorAttribute 场景感知（密码框直出、回车键动作）      │
├──────────────────────────────────────────────────┤
│ 键盘 UI（ArkUI 组件，软键盘面板页面）                   │
│   26 键 / 123 层、候选栏、编码栏、方案切换              │
├──────────────── N-API（napi-ohos）────────────────┤
│ wind-harmony（本仓 rust/，cdylib → libwind_harmony.so）│
│   类型投影 + 回调转 ThreadsafeFunction + hilog         │
├──────────────── 唯一一条依赖边 ────────────────────┤
│ wind-mobile（主仓门面，与安卓共用）                      │
└──────────────────────────────────────────────────┘
```

## 2. 绑定层 `wind-harmony`

- 对外形状**照抄** `wind-android` 的 `WindCore`：`press(PressKey, KeySource) → KeyResult`、
  `candidates(offset, limit)`、`select_candidate(index)`、`run_command(...)`、`focus_gained/lost`，
  反向通道 `on_candidates / on_hide_candidates / on_status / on_toast`。
  两端 ArkTS/Kotlin 壳的调用序列因此可以互相对照，`key_flow` 一类测试可以移植。
- N-API 表达不了带载荷的枚举，`PressKey`、`EngineCommand` 摊平成带 `kind` 的对象
  （安卓侧 `EditOp` 早已这么做）。
- 反向通道：核心的泵线程**不在 JS 线程上**，回调经 `ThreadsafeFunction`（NonBlocking）投回
  ArkTS 主线程，ArkTS 侧收到即可直接改 UI 状态，不必再 post。
- **host 可测**：投影类型与会话包装是纯 Rust；napi 宏与 `ThreadsafeFunction` 只在
  `cfg(target_env = "ohos")` 下编译。`cargo test -p wind-harmony` 在 Linux 主机上跑，
  数据取主仓 `build_dev/data`（同安卓）。
- 日志：tracing → hilog（domain `0x0057`，tag `WindRust`）。

## 3. IME 层要点（与安卓的差异）

- **组合态**：鸿蒙 API 12+ 的 `InputClient.setPreviewText(text, range)` 对应安卓
  `setComposingText`，`finishTextPreview()` 对应 `finishComposingText`。核心的
  `EditOp.SetComposition` 映射到前者；不支持预览文本的编辑框（`setPreviewText` 抛错）退化为只在
  编码栏显示、不写进编辑框——安卓上编码栏本就是浮层，用户体验一致。
- **面板**：`createPanel(SOFT_KEYBOARD, FLG_FIXED)` → `setUiContent('pages/Keyboard')`；
  面板高度由键盘页按屏宽与键行高算好后 `resize`。
- **进程隔离**：键盘面板与设置页是两个 Ability，不共享内存。设置页只写用户层 `config.toml`，
  键盘每次 `inputStart` 时检查配置文件修改时间，有变化就 `ReloadConfig`。
- **物理键盘**：`KeyboardDelegate.on('keyEvent')` → `key_down(vk)`，与安卓 `onKeyDown` 同路。

## 4. 数据目录

| 用途 | 路径（应用沙箱） | 对应安卓 |
|---|---|---|
| 出厂数据（rawfile 拷出） | `filesDir/data` | `filesDir/data` |
| 用户层 | `filesDir/user` | `Android/data/<pkg>/files` |
| 编译缓存与日志 | `filesDir/local` | `filesDir/rust/data/WindInput` |

rawfile 拷出按**应用版本号**判断：版本变了才重拷，未变时首屏零 IO。

## 5. 首轮范围

能用的拼音 / 五笔键盘为止：绑定层、输入法扩展、26 键 + 123 层、候选栏（横滑）、编码栏、
方案切换、中英切换、基础设置页。剪贴板、表情、九宫格、同步、方案导入、统计等后续阶段照安卓版补。
