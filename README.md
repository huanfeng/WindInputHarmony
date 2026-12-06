# 清风输入法 鸿蒙版 (WindInput Harmony)

轻量、快速、可定制的开源中文输入法——HarmonyOS NEXT 上的清风。

> 移植进行中，尚不可用。功能与交互以[安卓版](https://github.com/huanfeng/WindInputAndroid)为参照。

## 仓库范围

本仓库是鸿蒙端的壳与绑定层，输入法内核在主仓：

| 组件 | 技术 | 职责 |
|------|------|------|
| `entry/` | ArkTS | HAP：`InputMethodExtensionAbility` 对接、软键盘面板（ArkUI）、设置页 |
| `rust/wind-harmony` | Rust | N-API 绑定层（napi-ohos），把主仓的 `wind-mobile` 门面编成 `libwind_harmony.so` |
| [WindInput](https://github.com/huanfeng/WindInput) | Rust | 核心：输入引擎、词库、配置（与电脑版、安卓版共用） |

两仓**必须并列存放**（本仓以 path 依赖引用主仓的 `wind-mobile`）：

```
<workspace>/WindInput          主仓
<workspace>/WindInputHarmony   本仓
```

## 从源码构建

要求：HarmonyOS Command Line Tools（含 SDK、hvigor、ohpm、hdc）、JDK 21、Rust stable 与
`aarch64-unknown-linux-ohos` / `x86_64-unknown-linux-ohos` 目标。

```bash
scripts/build-rust.sh              # 交叉编译 libwind_harmony.so → entry/libs/
cd rust && cargo test -p wind-harmony   # 绑定层 host 单测（数据取主仓 build_dev/data）
hvigorw assembleHap                # 构建 HAP
```

架构见 [docs/architecture.md](docs/architecture.md)，进度见 [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md)。

## 许可证

- **本仓库自有代码**（ArkTS 壳、`rust/wind-harmony` 绑定层、文档）采用 [MPL-2.0](LICENSE)。
- **随包分发的核心**（主仓 WindInput，GPL-3.0-or-later）与词库数据各自适用其许可证，
  构建出的 HAP 作为整体按 GPL-3.0 分发（理由同安卓版 README）。
