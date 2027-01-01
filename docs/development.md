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
scripts/                     build-rust.sh、sync-data.sh、gen-rust-licenses.sh、sign-debug.sh、hdc.sh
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

## 核心版本与开源许可清单

`core-ref` 记主仓（WindInput）的提交号：发版或升级核心时更新成实际构建用的那个提交。
依赖有增减后重跑 `scripts/gen-rust-licenses.sh`；`notices.toml` 在本仓手工维护。

## 构建

```bash
scripts/build-rust.sh              # → entry/libs/{arm64-v8a,x86_64}/libwind_harmony.so
scripts/build-rust.sh debug x86_64 # 只编模拟器那一份
hvigorw assembleHap --mode module -p module=entry@default -p product=default --no-daemon
scripts/sign-debug.sh              # → entry-default-signed.hap
```

## 测试

| 层 | 跑什么 | 命令 |
| --- | --- | --- |
| Rust 单测 | 按键流 / 摊平投影 / 配置写入（host 上跑，不需要 SDK） | `cd rust && cargo test -p wind-harmony` |
| 交叉编译 | napi 包装、hilog 日志层（只在鸿蒙目标编译） | `scripts/build-rust.sh` |
| 模拟器 | 键盘弹出、打字上屏 | 见下「模拟器」 |

能在 Rust 层复现的问题不要拿到模拟器上试错（同安卓仓）。

## 模拟器

模拟器是 x86_64，装包前要编 `x86_64` 那份 `.so`（`scripts/build-rust.sh` 默认两份都编）。

**Windows 机上的 DevEco 模拟器（当前在用）**：在 DevEco Studio 的 Device Manager 里启动（经 ssh 起的 GUI
程序跑在无桌面会话里，必须在桌面上点），本机经 ssh 调那边的 hdc：

```bash
export WIND_HDC_SSH=user@windows-host       # 远端 hdc 在 DevEco 自带 SDK 里，脚本内写死了默认安装路径
scripts/hdc.sh install                      # scp HAP → hdc install → 启用并切到清风
scripts/hdc.sh shot /tmp/s.jpeg             # 截屏回本机
scripts/hdc.sh shell "uitest uiInput click 600 2000"   # 点屏（物理像素）
scripts/hdc.sh shell "hilog -x" | grep WindRust        # Rust 侧日志（domain 0x0057）
```

**本机 Linux 命令行模拟器**（`~/opt/command-line-tools/emulator/Emulator`）：`-noWindow` 模式在无 GPU 的机器上
EGL 选不到 config，系统服务起不来；要跑须在 Xvfb 下开窗口模式，Qt xcb 插件还依赖 `libxcb-icccm4 libxcb-image0
libxcb-keysyms1 libxcb-render-util0 libxcb-xinerama0 libxcb-xkb1 libxkbcommon-x11-0 libxcb-cursor0`。

`ime -s` 在清风已是当前输入法时会报错码 80，无害。

## 签名

真机和模拟器都只装签过名的 HAP。签名材料放本机 `signing/`（已忽略，绝不进仓库）。

调试包用 `scripts/sign-debug.sh`：取 SDK 自带的 OpenHarmony 公开测试密钥（`OpenHarmony.p12`）与
`UnsgnedDebugProfileTemplate.json` 现场生成证书链与 profile，签出 `entry-default-signed.hap`。
DevEco 模拟器接受这种签名；**真机**需要 AppGallery Connect 的调试证书（华为账号登录 DevEco 自动签名）。

发布包（上传 AppGallery Connect）用 `scripts/sign-release.sh`：

```bash
hvigorw assembleApp -p product=default -p buildMode=release --no-daemon   # 未签名 .app
scripts/sign-release.sh        # → build/outputs/default/WindInputHarmony-<版本>.app
```

签名材料放 `signing/release/`（不进仓库），需要哪些文件见脚本开头的注释。
脚本逐个签 .app 里的 HAP、带回 pack.info / pac.json 重新打包，再签 .app 本身。
发布证书签的包装不上设备；验证 release 构建时，把未签名 .app 里的 HAP 取出来用 `sign-debug.sh` 签了装模拟器。
版本名（`AppScope/app.json5`）只能是数字与点，不能带 `-beta` 之类的后缀，否则应用市场不收；每次上传 `versionCode` 都要加大。
上架后只能经应用市场更新（审核指南 3.13），应用内不做自建检查更新。
