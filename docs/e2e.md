# 端到端测试（emu-test）

鸿蒙版 `scripts/emu-test.sh` 与安卓 `WindInputAndroid/scripts/emu-test.sh` **同编号、同标题、同断言**：在 DevEco
模拟器上用 hdc 点键盘、读宿主输入框内容。结果对照表在 [parity.md](parity.md)「端到端用例对照」。

## 用法

```bash
export WIND_HDC_SSH=user@windows-host      # 脚本默认就是这个；本机直连 hdc 时 `unset` 并确保 hdc 在 PATH
scripts/emu-test.sh --list                    # 列出全部分组编号与标题
scripts/emu-test.sh                           # 构建 + 签名 + 安装 + 全跑
scripts/emu-test.sh --skip-install --only 21,5-13,48c   # 只跑选中分组（「24」= 24 及子组，「48c」只要 48c，「58-61」区间）
```

- 整轮在 `scripts/emu-lock.sh` 里（模拟器与别的任务共用，装包 / 点击 / 读结果必须成段独占）。
- 每轮先把脚本与 `scripts/emu-cases/*.sh` 拼成运行快照再执行（`scripts/emu-snapshot.awk`，同安卓），运行中改脚本不会读乱。
- `[0]` 前置与 `[14]` 收尾恒跑。分组之间若有依赖（前一组留下的状态），`--only` 要把前一组一并选上。
- 全套约 30–40 分钟（一次 hdc 是一次 ssh，按键间有等待）；优先 `--only` 跑受影响分组。
- 平台不适用 / 暂未覆盖的分组用 `skip_section "[编号] 标题" "原因"` 占位，输出 `SKIP` 并计数。

## 怎么测

| 环节 | 做法 |
| --- | --- |
| 宿主 | `pages/dev/InputDev`（EntryAbility 里的调试页，`aa start -a EntryAbility -b com.windinput.ime --ps page pages/dev/InputDev`）。框：`multi`（多行，默认测试框，等价安卓 TestPad「普通」）、`single`、`password`、`number`、`sentence`、`search`；`clear` 按钮清空全部框、`fill` 预填「前缀后缀」 |
| 读内容 | 每个框内容一变，宿主打 hilog：`InputDev <框名>="<JSON>"`（tag `WindDev`，domain 0x0057）。读框 = 取该框最后一行。**没有安卓坑 3**（空框把 placeholder 当 text），也比 dumpLayout 快得多；多行框还会打 `InputDev msel=起,止`（选区） |
| 点键 | 键盘是 Canvas 自绘，只能按坐标 `uitest uiInput click x y`。屏 1280×2832 px，density 3.5 px/vp（60vp 行高 = 210px），系统面板压在底部 157px。键盘顶 = 2832 − 157 − 4×210；字母层 / 123 层 / 九宫格的列权重与安卓同一份（`SYM_W`、`NUM_W`、`ROW_W`） |
| 工具栏 | 第 i 个图标中心 x = (10 + 49·i + 24.5)·3.5；快捷面板是 4 列 × 3 行，编辑面板 4 列 × 3 行 + 底行撤销 / 重做 |
| 命令合并 | `dev` 把设备命令攒进临时文件，`flush` 合并成**一次** `hdc shell`；任何读取（`get_pad_text` / `hd`）前自动 flush |

## 手势能力（uitest）

| 要做的 | 用什么 | 备注 |
| --- | --- | --- |
| 点击 | `uitest uiInput click x y` | |
| 长按不动抬手 | `uitest uiInput longClick x y` | |
| 长按弹气泡 + 横移选择 | `uitest uiInput drag x1 y1 x2 y2 速度` | 先按住再移动，等价安卓「DOWN → 等气泡 → MOVE → UP」 |
| 上滑 / 下滑 / 左滑 | `uitest uiInput swipe x1 y1 x2 y2 速度` | **速度参数有效**（px/s，实测 ≥3000 时 800px 约 0.6s，40000 约 0.2s）；低速（200/600）耗时 1.3s 以上 |
| 物理键 | `uitest uiInput keyEvent <KeyCode>`；组合键同一条里写多个键码 | A=2017…Z=2042、空格 2050、回车 2054、退格 2055、方向左 2014、`Back` |
| 多段路径（上滑后左移、左滑又回起点） | **做不到** | `uinput -S`（手写笔）的 `-d` / `-m` / `-u` 不能跨进程拼成一次触摸（`-m` 自成一次完整手势）。多段用例用单段终点近似，或标 SKIP |

## 鸿蒙特有的坑

1. **队列放文件，不放变量。** `get_pad_text` 常在 `$(...)` 子 shell 里调用，里面 flush 清空的变量队列不会传回父 shell，
   同一批命令被重发一遍（现象：空格点了两次、退格只删一个）。`dev` 用临时文件当队列。
2. **hdc 远端是 Windows cmd shell。** 命令串里不要出现 `\|`、嵌套双引号（`grep -E "a\|b"` 会被 cmd 拆开）；
   管道 `|` 写在双引号里是安全的。设备上命令用 `grep -E a|b` 前先确认没有空格被截断。
3. **输入法进程的沙箱 shell 读不到，配置要走 RPC。** 核心数据（config.toml、keyboard.toml、最近符号偏好）在
   `com.windinput.ime:inputMethod` 进程的沙箱里，`hdc shell`（uid shell）看不到、写不进，应用 Entry 的 `filesDir` 也与它不是同一处
   （实测往 Entry 的 `files/user/mobile/keyboard.toml` 写，输入法不读）。安卓脚本里「钉活跃方案 / 关候选编码灰字 /
   「123」钉成全键盘页 / 清最近符号」这类前置，鸿蒙版改走设置 App ↔ 输入法 RPC（[ipc.md](ipc.md)）：InputDev 页有三个按钮，
   `cfg-on`（`file.write` 写 `mobile/keyboard.toml`：`candidate_comment = false`、`number_page = "full"`）、`cfg-off`（`file.delete`）、
   `wubi86`（`core.runCommand` 选方案）。开跑时 `setup_baseline` 先点一下输入框拉起输入法进程，Back 收键盘露出按钮再点，
   [14] 收尾点 `cfg-off`。**不能直接读回**：活跃方案靠 [0] / [14] 的「aa 出汉字」行为探针守。
   不改配置的出厂默认是「123 → 九宫数字」，全键盘 123 层要从九宫底行左下「123」进（`full123`），那里的「返回」直接回字母层（`leave123`）。
   改其它配置（简入繁出、联想开关、keymap.toml 推文件…）的分组同理可经 RPC 写，暂未移植。
4. **`aa force-stop` 整个包会让系统输入法回落。** 重启后必须 `ime -e com.windinput.ime -f; ime -s com.windinput.ime`
   （`restart_pad` 已做），再 `aa start … InputDev`、重新 `load_widgets`。
5. **屏幕会息屏**（实测整轮中途黑屏，点击全落空、读框读到旧值）：开跑前 `power-shell wakeup; power-shell timeout -o 3600000`，
   收尾 `power-shell timeout -r`。
6. **模拟器与别的任务共用**：别的任务装包会覆盖 `com.windinput.ime`、切方案（实测被切成全拼）、把前台换成别的调试页。
   `emu-lock.sh` 只保证锁内独占，段与段之间可能被别人动过：每轮开跑都重新 `aa start` 到 InputDev，[0] 再用行为探针确认中文方案。
7. **系统会在宿主框上弹「粘贴 / 自动填充…」浮条**（点输入框触发），盖在框上方，不影响键盘与下方控件。
8. **clear 按钮不抢焦点**（`focusOnTouch(false)`）：`reset_pad` 点 clear 清空所有框并打基线日志，再点目标框保证有焦点、键盘弹出。
   清空是程序改文本，输入法侧靠 `onUpdateSelection` 作废组合 / 联想；上一组留下的层（123 / 九宫格）和语言模式
   不会被它复位——收尾要自己切回，同安卓。
9. **异步上屏。** 一次按键的结果可能在 0.3–0.7s 后才进框；`get_pad_text` 先在设备上 `sleep 0.6` 再读 hilog。
10. **没有无障碍节点。** 键、候选、面板格子是 Canvas 自绘，`dumpLayout` 里看不到（安卓 `uiautomator --windows` 能看到
   虚拟节点）。凡安卓靠「按文字 / 描述找节点」的断言（[42] 无障碍、[69] 面板标题、[74] 格子顺序…）鸿蒙只能按坐标点、
   用功能结果间接断言，或标 SKIP。
11. **密码框不归第三方输入法。** `InputType.Password` 的框由系统安全键盘接管（hilog 只有 `com.huawei.hmos.inputmethod`，截屏全黑），
   [29] 标 SKIP。
12. **uitest keyEvent 注入的按键 `unicodeChar` 为 0。** 输入法按键码兜底推字符（HardwareKeys.usLayoutChar），[44] 才进得了引擎。
13. **宿主清空不一定有任何回调。** 编码不写进宿主（默认不开内联）时，清空前后文本、光标都没变，selectionChange / textChange 都不来；
   靠 `reset_pad` 的「再点一下输入框」（键盘已显示又来 keyboardShow，对应安卓 onViewClicked）作废组合。
