# 贡献指南

感谢你对清风输入法鸿蒙版（WindInput Harmony）的关注！欢迎 Bug 报告、功能建议和代码提交。

## 签署 CLA（必须）

**所有贡献者在首次提交 Pull Request 前必须签署贡献者许可协议（CLA）**，与主仓
[WindInput](https://github.com/huanfeng/WindInput) 使用同一份协议，在任一仓库签署即覆盖全部清风输入法仓库。

1. 提交 Pull Request
2. CLA Assistant 机器人会在 PR 中发起签署请求
3. 在 PR 评论中回复：`I have read the CLA Document and I hereby sign the CLA`
4. 签署后 CLA 检查自动通过；状态没更新时评论 `recheck`

未签署 CLA 的 PR 无法合并。协议全文见 [CLA.md](CLA.md)。

## 许可证

本仓库自有代码（ArkTS 壳、`rust/wind-harmony` 绑定层）采用 [MPL-2.0](LICENSE)。
随包分发的核心（主仓，GPL-3.0-or-later）与词库数据各自适用其许可证，
因此**构建出的 HAP 整体按 GPL-3.0 分发**。详见 README「许可证」一节。

## Bug 报告与功能建议

本仓库是**鸿蒙版**仓库，只收集鸿蒙版的问题。电脑版（Windows / macOS / Linux）与核心引擎的问题请到
[主仓](https://github.com/huanfeng/WindInput/issues)提交；拿不准时先在这里提，我们会帮忙转到主仓。

请用 [Issues](../../issues) 的模板提交。输入相关问题请附：

- 机型、HarmonyOS 版本、输入法版本（设置 → 关于）
- 出问题的应用、复现步骤
- 「设置 → 关于 → 诊断信息」保存的诊断包（不含输入内容；发之前请自查）

## 开发环境

环境、构建、签名与模拟器见 [docs/development.md](docs/development.md)。提 PR 前请至少跑通：

```bash
scripts/build-rust.sh && hvigorw assembleHap
cd tests/host && pnpm install && pnpm test
```

涉及按键流 / 引擎行为时，加跑 `cd rust && cargo test -p wind-harmony`（需要主仓生成的词库数据）。

## 提交规范

使用 [Conventional Commits](https://www.conventionalcommits.org/zh-hans/)：`<类型>(<范围>): <描述>`，
类型：`feat` / `fix` / `docs` / `refactor` / `perf` / `test` / `chore` / `style`。

- Rust 代码用 `cargo fmt` 格式化，逻辑修改与格式化分开提交
- 改了绑定层导出，须同步改 `entry/src/main/cpp/types/libwind_harmony/index.d.ts`
- 依赖有增减时重跑 `scripts/gen-rust-licenses.sh` 并提交结果
- 出厂数据（`rawfile/data`）从安卓仓同步，不要在本仓直接改
- 改动影响主仓（PC 端共用的核心）时，请在 PR 中说明

## Pull Request 流程

1. Fork 本仓库，从 `main` 创建分支
2. 完成修改并通过上述检查
3. 按 PR 模板填写
4. 等待 CLA 检查与代码审查
