# 开发指南

架构见 [architecture.md](architecture.md)，进度见 [../IMPLEMENTATION_PLAN.md](../IMPLEMENTATION_PLAN.md)。

## 工程结构

```
AppScope/                    应用级配置（bundleName、版本号、图标）
entry/                       唯一 HAP 模块
├── src/main/ets/
│   ├── inputmethod/         输入法扩展：InputMethodService（入口）、ImeController（IME 层）、KeyboardState
│   ├── pages/               Keyboard（软键盘面板页）、Index（设置首页）
│   ├── entryability/        设置 App 入口
│   └── core/                数据目录（rawfile 拷出）
├── src/main/cpp/types/libwind_harmony/   Rust 绑定的 ArkTS 类型声明（手写）
├── src/main/resources/rawfile/           出厂数据（从安卓仓同步，勿直接改）
└── libs/<abi>/libwind_harmony.so         Rust 交叉编译产物（不进仓库）
rust/wind-harmony/           N-API 绑定层（napi-ohos）
scripts/                     build-rust.sh、sync-data.sh
```

## 环境

| 组件 | 用途 | 位置约定 |
| --- | --- | --- |
| HarmonyOS Command Line Tools | hvigor / ohpm / hdc / SDK | `~/opt/command-line-tools`（或设 `HARMONY_CLT_HOME`） |
| JDK 21 | hvigor（CLT 26.x 起） | 系统 |
| Rust + `aarch64-unknown-linux-ohos`、`x86_64-unknown-linux-ohos` | 绑定层 | rustup |
| 主仓 WindInput | `wind-mobile` path 依赖、单测数据 `build_dev/data` | 并列目录 |
| 安卓仓 WindInputAndroid | 出厂数据来源（`scripts/sync-data.sh`） | 并列目录 |

只做 Rust 交叉编译时，OpenHarmony 公开 SDK 的 `native/` 也够用（`OHOS_NDK_HOME` 指向含 `native/` 的目录）。

## 构建

```bash
scripts/build-rust.sh              # → entry/libs/{arm64-v8a,x86_64}/libwind_harmony.so
scripts/build-rust.sh debug x86_64 # 只编模拟器那一份
hvigorw assembleHap --mode module -p module=entry@default -p product=default --no-daemon
```

## 测试

| 层 | 跑什么 | 命令 |
| --- | --- | --- |
| Rust 单测 | 按键流 / 摊平投影 / 配置写入（host 上跑，不需要 SDK） | `cd rust && cargo test -p wind-harmony` |
| 交叉编译 | napi 包装、hilog 日志层（只在鸿蒙目标编译） | `scripts/build-rust.sh` |
| 模拟器 | 键盘弹出、打字上屏 | 见下「模拟器」 |

能在 Rust 层复现的问题不要拿到模拟器上试错（同安卓仓）。

## 模拟器

Linux 上没有鸿蒙模拟器（官方只支持 Windows / macOS），模拟器跑在一台 Windows 机上的 DevEco Studio 里，
本机经 `hdc` 远程连接装包。模拟器是 x86_64，装包前要编 `x86_64` 那份 `.so`。

## 签名

真机和模拟器都只装签过名的 HAP。签名材料（`.p12`、`.cer`、`.p7b`）放本机 `signing/`（已忽略，绝不进仓库），
在 `build-profile.json5` 的 `signingConfigs` 里引用。
