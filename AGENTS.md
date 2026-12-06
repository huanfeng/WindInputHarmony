# AGENTS.md — WindInputHarmony 协作约定

> 给在本仓工作的 AI/人类协作者。Rust 核心在邻仓 `../WindInput`，本仓经 N-API（napi-ohos）调用。
> 安卓版 `../WindInputAndroid` 是**同构参照**：功能、文案、交互先照它，鸿蒙特有的差异写进 docs/architecture.md。

## 三仓并列

```
<workspace>/WindInput           主仓（核心 + wind-mobile 门面）
<workspace>/WindInputAndroid    安卓版（参照实现）
<workspace>/WindInputHarmony    本仓
```

`rust/wind-harmony` 只 path 依赖主仓的 `wind-mobile` 一条边，**不要**另开 path 依赖到核心内部 crate。
判据同安卓：写下的东西换成 iOS 仍然要写一遍，它就该在 `wind-mobile` 里，而不是本仓。

## 绑定层：投影类型与 napi 包装分开

- 投影类型与会话逻辑是**纯 Rust**，host 上 `cargo test -p wind-harmony` 就能测；
- napi 相关代码只在 `cfg(target_env = "ohos")` 下编译（`#[cfg_attr(target_env = "ohos", napi…)]`），
  host 上不链接 `libace_napi`。新增导出时两边都要顾到：host 单测 + `scripts/build-rust.sh` 交叉编译。
- ArkTS 侧的类型声明 `entry/src/main/cpp/types/libwind_harmony/index.d.ts` 是**手写**的，
  改了导出必须同步改它（napi-ohos 不像 UniFFI 能生成）。

## ArkTS

- 遵守 ArkTS 严格模式：无 `any`/`unknown`、无解构、对象字面量须有显式类型。
- 键盘面板在 `InputMethodExtensionAbility` 进程（`com.windinput.ime:inputMethod`）里，与设置页
  （`EntryAbility`）**不共享内存**，只共享应用沙箱文件。安卓两者同进程、共用一个核心；鸿蒙上设置页如何
  取用核心（两进程各持一个核心是否安全）见 docs/architecture.md，定案前不要在设置页随手 `new WindCore`。

## 与安卓对等（docs/parity.md）

- 目标是**完整移植、行为一致**。动手实现某功能前先读 docs/parity/ 里安卓侧的清单与安卓源码，
  文案、默认值、阈值、时序照抄；做不到一致的（平台不支持）写进 parity.md「平台差异决定」，不要悄悄改。
- 完成一项就更新 parity.md 对应行的状态与证据（单测名 / emu 用例号）。

## 纯逻辑模块（host 上可测）

与平台无关的逻辑（手势状态机、布局/键位解析合并、皮肤解析、删除撤销、设置清单模型……）
单独成 `.ets` 模块，**不 import `@kit.*` / `@ohos.*`、不用 ArkUI 装饰器**，在 host 上用 vitest 跑：

```bash
cd tests/host && pnpm install && pnpm test
```

- 测试在 `tests/host/<与 ets 同构的路径>/X.test.ts`，**逐条移植**安卓 `app/src/test` 对应的 `XTest.kt`，
  用例名保留安卓的方法名，文件头注明来源。
- 模块代码要同时满足 ArkTS 严格模式（hvigor 编译）与 TS（vitest 转译）：用 class/interface 声明数据，
  不用对象字面量类型、索引签名、解构、`any`。
- TOML 不在 ArkTS 里解析：经绑定层 `tomlToJson` 转 JSON 后交给纯逻辑模块（模块的入参是解析后的对象），
  测试里直接喂对象。

## 设置界面文案：简短，长说明进 ⓘ

同安卓版 AGENTS.md：行副标题一句短话（约 20 字以内），取舍、限制、隐私说明放进 ⓘ 说明（≤ 100 字）。

## 提交

- 按 IMPLEMENTATION_PLAN.md 的阶段提交，每个提交可构建、测试通过。
- 不用 `git add -A` / `git add .` / `git commit -a`；提交走 `git commit --only -- <路径…>`。
