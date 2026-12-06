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

## 测试命令通道与界面读取（补 SKIP 分组用）

**写输入法沙箱里的配置**（`run_cmd` / `kb_cmd`，`pages/dev/InputDev` 的 cmd 框）：`hdc shell` 进不了两个沙箱，公共事件
（`cem publish`）对本页订阅实测收不到，`/data/local/tmp` 与 `hdc file send` 往 app 沙箱写都被 SELinux 拒绝；唯一通的是
`uitest uiInput inputText` 往页面里的框灌字。cmd 框类型是 **NEW_PASSWORD**——输入法对它直出字符，普通框 / 关了软键盘的框
都会被输入法转成汉字（实测 `kb:` 变成「种子：工=…」），灌完按回车（`keyEvent 2054`）触发 `onSubmit` 执行，提交同时收起键盘。
命令（逗号隔开，参数里不要出现空格 / 引号 / `|`，值里的 `~` 在设备侧换成 `,`，载荷用 base64；全部见 InputDev.ets 文件头）：

| 命令 | 作用 |
| --- | --- |
| `kb:键=值` / `kbs:节:键=值` / `kbdrop:键` / `kbreset` / `kbdel` | 改 `mobile/keyboard.toml`（`[ui.android]` 基线 = `candidate_comment=false` + `number_page="full"`）。键盘项在输入法下次弹键盘时重读，`kb_cmd` = 命令 + 点测试框重新弹出 |
| `cfg:点分键=值` / `cfgs:点分键=<b64>` / `cfglist:点分键=a~b` | 核心配置（configSet + ReloadConfig，即时生效） |
| `f64:根/路径=<b64>` / `fdel:根/路径` / `fread:根/路径` | 写 / 删 / 读输入法沙箱文件（根：user / mobile / local / tmp）；`read_file 根/路径` 取读回的文本 |
| `schema:id` / `rpc:方法:<b64 JSON>` | 切方案 / 通用 RPC |

**读界面**（`ui_dump` → `ui_find` / `ui_tap` / `ui_has` / `cand_texts` / `ui_bg`）：`uitest dumpLayout` 在键盘显示时**能读到输入法窗口里的
ArkUI 节点**——键、左列符号、候选、面板格子标签都是 `Text` 节点（`text` = 读屏名），面板底色在 `backgroundColor`
（当前方案 / 开关选中靠底色认）。`accessibilityText` 不进 `description`。设置页的 `id` 与文字都在，按钮 / 行按 id 或文字点。
候选条里的候选读 `cand_texts`，比按宽度估坐标准。

**设置页 / 宿主页切换**：两个页面都是 EntryAbility 的 `loadContent`，`aa start` 只有进程新起时才换页，所以 `settings_start`
（force-stop 整个包 + `ime -e/-s` + `aa start --ps settings_page …`）与 `back_to_pad`（= `restart_pad`）要成对用。

## 手势能力（uitest）

| 要做的 | 用什么 | 备注 |
| --- | --- | --- |
| 点击 | `uitest uiInput click x y` | |
| 长按不动抬手 | `uitest uiInput longClick x y` | |
| 长按弹气泡 + 横移选择 | `uitest uiInput drag x1 y1 x2 y2 速度` | 先按住再移动，等价安卓「DOWN → 等气泡 → MOVE → UP」 |
| 上滑 / 下滑 / 左滑 | `uitest uiInput swipe x1 y1 x2 y2 速度` | **速度参数有效**（px/s，实测 ≥3000 时 800px 约 0.6s，40000 约 0.2s）；低速（200/600）耗时 1.3s 以上 |
| 物理键 | `uitest uiInput keyEvent <KeyCode>`；组合键同一条里写多个键码 | A=2017…Z=2042、空格 2050、回车 2054、退格 2055、方向左 2014、`Back` |
| 长时间按住 | `swipe` 低速：速度下限 200 px/s，1100 px 的横滑约 8 秒；在后台起这条 hdc 命令，期间读界面 | 联想 5 秒不收（[92]） |
| 长按中英键竖排菜单选项 | 先 `longClick` 读键盘打的 `WindMenu` 日志（标签@行中线 y，窗口 vp），再 `drag` 从中英键滑到那一项 | 面板窗口顶 = `panel_top`（px） |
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
   改其它配置（简入繁出、联想开关、keymap.toml 推文件…）的分组经 InputDev 的通用命令通道写，见上面「测试命令通道与界面读取」。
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
10. **键、候选、面板格子在 dumpLayout 里是 `Text` 节点**（键盘 / 候选条的虚拟节点另一任务已加，面板格子本来就是 ArkUI 组件），按文字找，
   不再只能按坐标点；但 `accessibilityText` 不进 `description`，「当前方案 / 选中」靠 `backgroundColor` 区分（`ui_bg`）。
   工具栏图标、编辑工具栏的预览槽 / 徽章仍没有文字描述，按版面关系换算（见 emu-cases/toolbar-edit.sh 文件头）。
11. **密码框不归第三方输入法。** `InputType.Password` 的框由系统安全键盘接管（hilog 只有 `com.huawei.hmos.inputmethod`，截屏全黑），
   [29] 标 SKIP。
12. **uitest keyEvent 注入的按键 `unicodeChar` 为 0。** 输入法按键码兜底推字符（HardwareKeys.usLayoutChar），[44] 才进得了引擎。
13. **宿主清空不一定有任何回调。** 编码不写进宿主（默认不开内联）时，清空前后文本、光标都没变，selectionChange / textChange 都不来；
   靠 `reset_pad` 的「再点一下输入框」（键盘已显示又来 keyboardShow，对应安卓 onViewClicked）作废组合。
14. **`aa start` 不会给已在运行的 EntryAbility 换页。** `onNewWant` 只记 page 参数、不重新 `loadContent`；设置页 ↔ 宿主页切换必须先 `aa force-stop`（输入法进程随之重启，要重新 `ime -e/-s`）。
15. **宿主页没有键盘时按 Back 会退出宿主页**（回到上一个应用）。`run_cmd` 的回车提交已经把键盘收了，之后点测试框重新弹出，不要再按 Back。
16. **hdc shell 的命令串里不能有换行**（Windows cmd 只执行第一行），设备上的 sh 又会把参数里的 `|` 当管道：给 `inputText` 的命令串用 `~` 代 `,`。
17. **宿主页聚焦键盘遮挡区里的框会把整页往上顶**，之后所有按钮坐标都变：cmd 框放在 clear 之上、键盘顶之上。
18. **系统面板里的候选 / 键节点读不到「当前」态**：靠 `backgroundColor` 区分。
19. **hilog 单行约 4KB，`read_file` 读回大文件会截断成空**：判文件在不在用 `file_exists`（InputDev `fstat`，只回状态）；`read_file` 只用来读小配置。
20. **InputDev 的框记日志时把输入法预览文本（内联编码）拼回正文**：ArkUI `onChange` 把预览单独作第二个参数给，安卓的组合文本则在 EditText 内容里，断言按安卓口径。
21. **标点「时中时英」多半是方案覆盖残留**：[58]–[61] 被打断会留下 `user/schema_overrides/wubi86.toml` 的 `[punct] mode = "english"`（方案级意图），手动拨回中文只在本代际有效，切一次方案又回英文；那组「备份 → 跑 → 写回」会把残留一轮轮传下去。前置里删掉并 `reload`。另：`emu-test.sh` 里 `[0]` 段在 `run_cmd` 等辅助函数定义之前，要用它们的前置放到函数定义之后。
