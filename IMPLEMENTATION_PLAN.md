# 鸿蒙移植实施计划（首轮：可用的拼音 / 五笔键盘）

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

## Stage 4: 键盘完善
**Goal**: 123 层 / 符号、Shift 与大写锁定、回车键动作标签、方案切换菜单、长按副字符、深浅色；
上屏后的联想候选占住候选栏时工具行（方案 / 收起）无从点到，参照安卓的工具栏与候选栏关系处理
**Success Criteria**: 模拟器手动走查清单全过
**Status**: Not Started

## Stage 5: 设置页
**Goal**: 方案启用与排序、双拼布局、模糊音等核心开关（读写 config 经核心 config_api）、开源许可页
**Success Criteria**: 设置改完回到输入框，键盘行为随之变化
**Status**: Not Started
