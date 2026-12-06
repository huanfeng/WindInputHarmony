<!-- 安卓侧功能清单：读 WindInputAndroid b4a588a 代码整理（2026-12-06），行号以该提交为准。仅作对照参考，以安卓代码为准。 -->

以下清单全部来自代码，行号取自当前工作区。我只读了代码，没改任何文件，也没在设备上跑过，所以「待确认」几条是没法从代码里确定的。

缩写：`S`=service/WindInputImeService.kt，`KV`=keyboard/KeyboardView.kt，`KL`=KeyboardLayout.kt，`BV`=BarView.kt，`CB`=CandidateBarView.kt，`KP`=KeyPopupManager.kt，`BGM`=BackspaceGestureMachine.kt，`BG`=BackspaceGesture.kt，`LT`=LayoutTweaks.kt，`RS`=core/RustSession.kt，`DU`=service/DeleteUndo.kt。「核心 API」列写 `core.xxx`，指 `uniffi.wind_android.WindCore` 的方法名，经 `RS` 调用。

## 一、功能点总表

### A. 按键手势（KeyboardView）

| 区域 | 功能 | 行为要点 | 安卓实现位置 | 核心 API | 安卓系统特有依赖 |
|---|---|---|---|---|---|
| 点按 | 抬手才提交 | 按下只做高亮、震动、音效、预览，**抬手**才上屏。落进键缝或占位空白时归「同行水平最近的键」。 | KV:1277-1283, 1185 | 无 | 无 |
| 点按 | 漂移容差 | 以按下的键为准，手指在该键矩形外扩（键缝一半 + touchSlop）内仍算原键。超出且上滑量小于阈值（40dp）的一半就取消，这次点按作废。 | KV:1106-1122；TapHit.kt:14-32 | 无 | `ViewConfiguration.scaledTouchSlop` |
| 点按 | 按下高亮最小可见时长 | 抬手后高亮至少保持 70ms（约 4 帧），快点也要亮一下。 | KV:32, 1252-1264 | 无 | Handler |
| 多指 | rollover | 新手指落下时，上一指若没在手势中，就按单击收尾、改跟新手指。上一指在气泡、空格滑动、退格手势、长按已触发、上滑气泡中任一状态时，第二指被忽略。落在左列符号区的第二指也忽略。 | KV:951-967, 988-990 | 无 | MotionEvent 多点触控 |
| 多指 | 取消 | `ACTION_CANCEL` 只清状态，不提交按键。 | KV:979-983 | 无 | 无 |
| 长按 | 字符气泡 | 按住 `longPressDelayMs`（默认 300ms，可选 200/300/450）后弹出气泡，横移选择，抬手上屏选中项。气泡显示中英标点形态，抬手按**下标**映回布局里的 ASCII 字符。弹出时再震动一次。 | KV:500-530, 1022-1024, 1141-1142；KP:77-118 | 无 | PopupWindow |
| 长按 | 字母键气泡内容 | 固定三项「大写 \| 上滑符号 \| 小写」，初始高亮中间的符号，长按不动抬手出符号。没有上滑符号时退回「小写、大写」两项。 | KL:104-122 | 无 | 无 |
| 长按 | 气泡选中规则 | 手指下滑出键位下沿即取消，抬手不上屏也不补单击。边缘键被屏幕夹偏时，手指移动超过 8dp 才改按真实位置选。 | KP:180-209, 193 | 无 | 无 |
| 长按 | 气泡选大写字母 | 按「Shift + 小写」发出，与单次 Shift 同路径。 | KV:1177-1180 | `core.press(Char, shifted=true)` | 无 |
| 长按 | 气泡选符号 | 走 `symbolActionFor`。ASCII 经引擎。非 ASCII 的字面字符（如中文模式 j 上滑的 `”`）用 Commit 直接上屏。中文标点关闭时，字面引号退回半角 `"`。 | KV:1193, 1524-1528 | `core.press` / `core.pressLiteral` | 无 |
| 长按 | 九宫格编码键气泡 | 内容是「大写、数字、小写」，选中项原样上屏（有编码先顶首选），不进编码。 | KV:1173-1175；KL:326-333 | `core.pressLiteral` | 无 |
| 长按 | 空格长按 | 设置 `space_long_press` 为 `none`（默认）、`switch_ime` 或 `voice`。触发时先丢弃编码。`voice` 在没有语音输入法时退回切换输入法。触发后抬手不补空格。 | S:1591-1600；KV:532-533 | `core.keyDown(ESC)`（经 `abandonComposition`） | `InputMethodManager.showInputMethodPicker`；`enabledInputMethodList` 里找 `mode==voice` 的子类型，API28+ 用 `switchInputMethod`，否则 `setInputMethodAndSubtype` |
| 长按 | 中英键竖排菜单 | 按住不抬手，弹出竖排菜单：各方案（能用九宫格的多一项「xx · 九宫格」）加最后一项「切换输入法」。初始高亮当前方案。手指上移超过 touchSlop 才开始改选。手指还在菜单下沿以下时保持初始项，抬手作罢。抬手选中项即切换。 | S:1700-1726；KV:513-529, 1033-1038, 1127-1133；KP:127-172, 185-190 | `core.schemas`、`core.runCommand(SelectSchema)` | PopupWindow |
| 长按 | 无菜单回退 | 核心没起来时，长按中英键退回打开快捷面板。 | S:1602-1606 | `core.schemas` | 无 |
| 上滑 | 副字符气泡 | 上移超过 16dp 且大于横向位移，就长出气泡。气泡悬在指尖上方 40dp，跟指尖走。超过 40dp「上膛」：字号 24 变 30、加粗、强调色，并震动一次。抬手才上屏，滑回阈值内再抬手作罢。 | KV:1067-1087；KP:237-277 | `core.press`（符号走 `symbolAction`） | 无 |
| 上滑 | 开关与角标 | 开关 `gesture_swipe_symbols`（默认开）。字母键角标由 `show_swipe_hints`（默认开）控制，关了只是不画，功能仍在。非字母键角标始终画。字母键角标在顶部居中，其余在右上，主字下移 4dp。 | KV:814-840 | 无 | 无 |
| 上滑 | 英文模式副字符 | 用 `enSwipeUp` 覆盖，如 h 的 `"` 变 `'`、j 的 `”` 变 `&`、m 的 `\` 变 `/`。 | KL:100-101；qwerty.toml | 无 | 无 |
| 上滑 | 九宫格键上滑 | 出真数字，用 Commit 原样上屏，有编码先顶首选。 | KV:1163-1165 | `core.pressLiteral` | 无 |
| 上滑 | 次选 / 三选（R7） | 开关 `second_candidate_swipe`、`third_candidate_swipe`（默认关）。空格或中英键的上滑本是空槽，开后绑定 `candidate_2` / `candidate_3`。仅在 composing 且候选数足够时生效，不画角标，用户绑过的不覆盖。 | S:309-316, 1196-1197；KeymapMerge.kt:379-388；KV:814 | `core.selectCandidate` | 无 |
| 下滑 | 用户键位下滑 | 只有 keymap 绑了 `swipe_down` 的键才有。流程同上滑（16dp 进入，40dp 上膛，抬手执行，可反悔），没有气泡，靠键帽底部角标提示。这类键向下漂移不判取消。 | KV:1088-1110, 1135-1139, 826-830 | 无 | 无 |
| 空格 | 滑动移光标 | 开关 `gesture_space_cursor`（默认开）。横向超过 16dp 进入，之后每 12dp 一步，每步发一次 DPAD_LEFT/RIGHT。进入后不再出空格，抬手不补空格。 | KV:1043-1059, 1170；S:1729-1734 | 无 | `sendDownUpKeyEvents(DPAD_LEFT/RIGHT)` |
| 退格 | 单击 / 连删 | 单击删一个，进引擎（见下方「退格键与引擎」）。按住超过 `longPressDelayMs` 后每 50ms 连删一次。 | BGM:81-95, 225；KV:461-493 | `core.press(Backspace)` | `sendDownUpKeyEvents(KEYCODE_DEL)`（引擎不接时） |
| 退格 | 左滑扩选 | 开关 `gesture_backspace_select`（默认开）。左滑超过 16dp 进入，每 12dp 多选一字。回到 8dp 内退出，选区收回光标。抬手删除选区。**有编码时不动正文**，抬手只清编码。 | BGM:138-142, 176-182；S:1743-1764 | `core.keyDown(ESC)`（清编码） | `getExtractedText`、`setSelection`、`commitText("")` |
| 退格 | 上滑双选项气泡 | 上滑超过 16dp 出气泡。左格是垃圾桶（清空整框），右格是「\|←」（删光标前全部）。上滑超过 40dp 才算选中，未达就反悔。手指偏左超过 28dp 选清空。阈值回差为 4dp。抬手执行：有编码就清编码，否则删。 | BGM:184-195, 40-50；BG:287-345；S:1770-1827 | `core.keyDown(ESC)` | `beginBatchEdit`、`getTextBeforeCursor`、`getTextAfterCursor`（取 100000 字）、`deleteSurroundingText` |
| 退格 | 下滑恢复 | 仅当 `canRestoreDeleted`（非 composing 且有记录）才进入。下滑超过 16dp 出「↶ 恢复」气泡，超过 40dp 变强调色，抬手恢复。 | BGM:134-137, 198-201；BG:364；S:1873-1885 | 无 | `commitText(before,1)`、`commitText(after,0)`（光标停在两段之间）、`getSurroundingText`（API31+）或 `getExtractedText` |
| 退格 | 手势模式切换 | 每次移动按当前位置重判模式，一次按压内可来回切。收起气泡后须先回到水平原点附近（左移量不超过 16dp）才允许进入扩选。 | BGM:97-143, 102 | 无 | 无 |
| 退格 | 覆盖限制 | 用户键位覆盖对退格键一律不收，会告警。 | KeymapMerge.kt:325-328 | 无 | 无 |
| Shift | 单次 / 双击锁定 | 单击切换大写。300ms 内二连击进入锁定，锁定态再点解除。出字后单次 Shift 自动复位（仅对 Text 键，锁定保持）。锁定键面显示 `⇪`。 | KV:1450-1471, 1505-1511, 866-869 | `core.press(Char, shifted)` | 无 |
| Shift | 有编码时变「分词」 | composing 且引擎给出分隔符（`separatorKey`）时，⇧ 键面写「分词」，发的是该分隔符（全拼是反引号，双拼和五笔整句是 `'`）。composing 且没有分隔符的方案里按 ⇧ 被忽略。 | KV:857-858, 1451-1457 | `core.separatorKey` | 无 |
| Shift | 自动大写 | 开关 `auto_cap`（默认开）。条件：英文输入（`latinInput`）、非密码框、非 composing、非 URL / 邮箱框、非 TEXT 类，且 `getCursorCapsMode(inputType)≠0`。给单次 Shift，条件消失时只撤回自动给的那次。已锁定或不在字母层时不动。 | S:690-711；KV:1292-1306 | `core.setPrecedingText` | `InputConnection.getCursorCapsMode` |
| 键面 | 字母大小写 | 中文模式键面大写，英文模式小写，按 Shift 或锁定后大写。 | KV:878-884 | 无 | 无 |
| 键面 | 标点形态 | 布局写 ASCII，显示按 `chinesePunct`（`chineseMode && chinesePunct`）换成中文形态。成对符号只显示左半。 | Punct.kt:60-71；S:1066 | `onStatus` | 无 |
| 键面 | 中英键 | 键面同时写「中」「英」，当前模式那个字大且用正文色，另一个小且用提示色。 | KV:906-923 | `onStatus.latinInput` | 无 |
| 键面 | 空格上方案名 | 英文显示「英文」，否则显示当前方案名（灰字）。数字键盘的空格写「空格」。 | S:879-884；KV:797-800 | `core.schemas` | 无 |
| 键面 | 回车 | composing 时写「确定」，否则写 enterLabel（见 D 区），默认「换行」。回车是强调色键，由布局的 accent 决定。 | KV:861-865 | 无 | 无 |
| 键面 | 字号 | 两个字及以上的功能键用 16sp，否则 20sp，乘 `labelScale`。 | KV:888-889 | 无 | 无 |
| 反馈 | 震动 | 开关 `haptic`（默认开），强度 `haptic_strength`（默认 30，5–100）。三档：原语 `PRIMITIVE_CLICK`（API30+，按强度缩放）；能调幅则 12ms 脉冲、幅度 = 强度×255/100；都不行则时长 4ms + 强度×16/100 ms。标记 `USAGE_TOUCH`。没有振动器时退回 `performHapticFeedback(KEYBOARD_TAP)`。 | KeyHaptics.kt:34-117 | 无 | `Vibrator`/`VibratorManager`、`VibrationAttributes`/`AudioAttributes`（API33 前）、`HapticFeedbackConstants` |
| 反馈 | 震动触发点 | 按下、长按触发、上滑过阈值、退格气泡切换、左列点击、候选按下、面板图标点击。 | KV:1015, 512, 1083；BG:174, 222；CB:404 | 无 | 无 |
| 反馈 | 按键音 | 开关 `sound`（默认关）。空格、退格、回车、其它四种音色，音量跟随系统触摸音量（`-1f`）。 | KV:1224-1238 | 无 | `AudioManager.playSoundEffect(FX_KEYPRESS_*)` |
| 反馈 | 按键预览气泡 | 开关 `key_preview`（默认关）。仅非功能键的 Text 键，52×56dp、26sp，悬在键上方。长按弹气泡时先关预览。 | KV:1016-1018；KP:42-58 | 无 | PopupWindow |
| 无障碍 | 虚拟节点 | 每个键和左列每格报成按钮节点。读屏念：删除、空格、中英切换、表情、符号、数字键盘、重输；Shift 按状态念「上档 / 上档，已开 / 大写锁定 / 分词」；左列念「左列·符号」和「自定义」。双击等同点按。 | KV:1344-1446 | 无 | `ExploreByTouchHelper` |

### B. 布局与数据

| 区域 | 功能 | 行为要点 | 安卓实现位置 | 核心 API | 系统依赖 |
|---|---|---|---|---|---|
| 布局 | 三层 + 九宫格 | `KeyboardLayer`：LETTERS（26 键）、SYMBOLS（123）、NUMBER（数字键盘）。九宫格 `t9` 不是独立层，开启时替代 LETTERS。 | KL:125, 341-355；LayoutRepository.kt:24-50, 99 | 无 | 无 |
| 布局 | 三级解析 | 顺序：`<用户根>/mobile/layouts/{id}.toml`，然后 `data/layouts/{id}.toml`，最后代码内置。按 路径+mtime+长度 缓存，解析失败静默回退内置。启动时后台线程预热。 | LayoutRepository.kt:46-79；S:181-185 | 无 | 无 |
| 布局 | TOML 字段 | 见第三节「布局 TOML 字段」。 | LayoutRepository.kt:119-229；qwerty.toml 头注释 | 无 | 无 |
| 布局 | 26 键（竖 / 横） | 行 1：qwertyuiop 上滑 1-0。行 2：asdfghjkl 两侧各半键缩进，上滑 `~!@#%"”*?`。行 3：⇧ + zxcvbnm（上滑 `()-_:;\`）+ ⌫（两端各 1.5 宽）。底行：符号 1.35 \| 123 1.15 \| `,` \| 空格 2.95 \| `.` \| 中英 1.15 \| 换行 1.4，总权重 10。逗号长按 `,;:"'\`，句号长按 `.?!^`。 | qwerty.toml；KL:244-264 | 无 | 无 |
| 布局 | 底行三种排法 | `bottom_row`：`split` 为出厂；`sym` 把逗号句号合并成一键（中文点按出逗号，英文出句点，长按 `,.;:"'\?!^`，上滑出另一个）；`merge` 再把「符号」键并进 123。按动作认键，用户自定义过底行就原样放过。 | LT:304-333, 273-283；S:303-305 | 无 | 无 |
| 布局 | 123 层 | 行 1：1234567890。行 2：`-/:~()^@"'`。行 3：「1234」\| `.` `,` `\` `?` `!` \| 半角句点（Commit，英文模式改出 `;`）\| ⌫。底行：符号 \| 返回（强调色）\| ☺ \| 空格 5.1 \| 换行。`^` 英文出 `_`，`\` 英文出 `'`。 | KL:271-296 | 无 | 无 |
| 布局 | 数字键盘 | 左列前三行是占位，由视图画可滚动的符号列。数字、句点用 Commit 原样上屏。右列 ⌫、空格、换行（跨 2 行）。底行：符号 \| 返回（强调色）\| 0 \| `.` \| 占位。 | KL:298-320；number.toml | `core.pressLiteral`（仅文本缓冲模式收） | 无 |
| 布局 | 「123」键先进哪页 | `number_page`：`pad9`（默认）先进九宫数字键盘，`full` 先进 123 全键盘。pad9 下数字页左下「符号」换成「123」去 123 全键盘页，123 页的「1234」去数字页。数字键盘的「返回」回到进入前那层。 | KV:1472-1491, 1323-1324；LT:339-341；S:642 | 无 | 无 |
| 布局 | 九宫格拼音 | 左列占位（画标点或读法列）。右列 ⌫、重输、0、换行（纯文本）。键：分词（`'`，空闲时键面 `@#`）、ABC、DEF、GHI、JKL、MNO、PQRS、TUV、WXYZ。底行：符号 \| 123 \| 空格 2.2 \| 中英 \| 换行。 | KL:341-355；t9.toml | `core.keypadSupported`、`core.setKeypad`、`core.keypadActive` | 无 |
| 布局 | 九宫格是否提供 | 方案设置里的开关 + 核心判定能用。全拼默认开、双拼默认关，英文方案恒不提供。配置存 `t9.enabled_schemas` 和 `t9.disabled_schemas`（逗号分隔 id）。 | T9Availability.kt:212-226；S:926-930 | `core.schemaSettings(id).engineType`、`core.keypadSupported` | 无 |
| 布局 | 九宫格形态同步 | 当前方案记着用九宫格就 `setKeypad(true)`。设置里关了则撤掉记着的布局。英文一律 26 键。方案记在 statePrefs `t9_schemas`，按方案记。核心判定 `keypadActive` 才真换布局。 | S:961-984, 907-915 | `core.setKeypad`、`core.keypadActive` | SharedPreferences `ime_state` |
| 布局 | 九宫格不套改写 | 九宫格不应用底行改写和键位覆盖。 | S:299 | 无 | 无 |
| 布局 | 左列符号（数字框） | 键 `number_side_symbols`（`\n` 分隔，单项最多 4 码点，去空白、去重）。出厂 `+ - * / % = , : @ # ( )`。键不存在是出厂，空串是清空（只剩齿轮格）。 | NumberSideSymbols.kt:129-149；S:852-858 | 无 | 无 |
| 布局 | 左列符号（电话框） | 固定 `* # + - ( ) , ;`，不可配，不带齿轮格。 | S:421, 852-857 | 无 | 无 |
| 布局 | 左列符号（九宫格拼音） | 键 `t9.side_symbols`，出厂 `，。？！、：；…～“”@`，带齿轮格。 | T9SideSymbols.kt:247-252；S:975-980 | 无 | 无 |
| 布局 | 左列行为 | 每格高 0.75×行高，竖拖滚动、抬手惯性、不回弹。点选原样上屏（有编码先顶首选）。拖动过程中的那一下不算点选，滑行中按下只是「停」。齿轮格：数字框打开设置「键盘 → 数字符号」，九宫格打开方案设置的 T9 组。 | KV:365, 597-752；S:1945-1953 | `core.pressLiteral`、`core.selectCandidatePlain(0)` | `OverScroller`、`VelocityTracker` |
| 布局 | 九宫格逐段拼音读法 | 打字时左列改列「下一段拼音读法」，点一个就锁定该读法，核心重算并推一帧候选。设置 `t9.side_readings`（默认开），关了左栏一直是标点。双拼核心不给读法。字号按列宽缩放。 | S:993-1004；KV:246-256, 659-663 | `core.leadingReadings`、`core.setLeadingReading` | 无 |
| 布局 | 九宫格「分词」键 | 空闲时点击不进引擎，候选栏列出 `@ # * & % / _ - + = $ ~ ^ \ \| ( ) [ ] { } < > 《 》 【 】 ·`。点选原样上屏并记入最近符号。组码时是切音节。 | S:370-373, 1228-1231, 2280-2294, 1408-1414 | `core.press(Keypad("'"))`（组码时） | 无 |
| 布局 | 重输键 | 九宫格右列，等价清编码。 | RS:240-243 | `core.keyDown(ESC)` | 无 |
| 布局 | 方案与布局 | 只有 qwerty 这一份字母布局，五笔 / 拼音 / 双拼共用 26 键。差异来自引擎：分隔符（`separatorKey`）、英文方案、九宫格。键盘选择列表是「方案 × 布局」展开。 | S:943-945；panels/KeyboardChoices.kt | `core.schemas` | 无 |
| 布局 | 隐藏方案 | `hidden_schemas`（设置「在手机上隐藏」）里的方案不进键盘列表和快捷面板。 | S:946-947, 1918 | `core.schemas` | 无 |
| 键位覆盖 | 三层叠加 | 出厂预设（`keymap_preset`）→ 设置页编辑器写的文件 → 用户手写 `mobile/keymap.toml`，逐手势覆盖。按文件戳判断重读。 | KeymapRepository.kt:486-528 | 无 | 无 |
| 键位覆盖 | 格式 | `version=1`；`[layer.{letters,symbols,number}.{key,bottom}.<键id>]`；手势：`tap`（阶段 1 不支持，会告警）、`swipe_up`、`swipe_down`、`long_press`（数组）。输出：字符串、`{char}`、`{text}`、`{template}`、`{phrase}`、`{func}`。version 高于 1 则整份忽略。 | KeymapParser.kt:95-243 | 无 | 无 |
| 键位覆盖 | func 白名单 | 白名单：`punct_toggle one_hand undo redo symbol_page clipboard select_all cut copy paste history para_start para_end candidate_2 candidate_3`。已实现的是除 `history` 外全部，`history` 告警跳过。 | KeymapParser.kt:105-108；KeymapMerge.kt:268-271；S:1181-1199 | `core.runCommand(TogglePunct)`、`core.phrases()` | 无 |
| 键位覆盖 | 模板 | `{date}`、`{date_cn}`、`{time}`、`{time_s}`、`{datetime}`、`{year}`、`{month}`、`{month_2}`、`{day}`、`{day_2}`、`{hour}`、`{minute}`、`{weekday}`（星期X）、`{timestamp}`（秒级，本地时区）。认不出的占位符原样输出。上屏时现算。 | KeyTemplate.kt:433-455；KV:1216-1219 | 无 | 本地时区 |
| 键位覆盖 | phrase | 取命令短语编码对应的第一条启用项，优先用 `preview` 展示文本。 | S:1202-1209 | `core.phrases()` | 无 |
| 键位覆盖 | 键位 id 规则 | 字母数字取字符本身；`comma`、`period`；其它标点是 `x`+十六进制码点；Commit 键是 `c_`+…；功能键用动作名；九宫格是 `kp_<键>`、`kp_separator`。同层重复加 `-2`。 | LayoutIds.kt:60-82 | 无 | 无 |
| 键位覆盖 | 内置预设 | `cn_marks`（z x c v m 上滑为 `《 》 「 」 ·`）、`cn_brackets`（z x c v b n 上滑为 `（ ） 【 】 〔 〕`）、`edit_swipe_down`（z x c v 下滑为全选 / 剪切 / 复制 / 粘贴）。 | assets/data/keymap_presets/*.toml | 无 | 无 |
| 键位覆盖 | 长按气泡只收单字符 | 多字符项跳过并告警。 | KeymapMerge.kt:346-353 | 无 | 无 |
| 单手 | 单手模式 | `one_hand`：`off`（默认）、`left`、`right`。键盘收窄，让出屏宽 18% 的一条放「换边」「退出单手」。右手模式键盘靠右、条在左。候选条区仍满宽。`one_hand_last` 记上次的边，开关键回到那边（默认右）。 | S:1306-1335；OneHandStrip.kt:101-113 | 无 | `displayMetrics.widthPixels` |
| 单手 | 只露条区时 | 面板区整体隐藏（含单手条）。 | S:488-490 | 无 | 无 |
| 横竖屏 | 键行高 | 竖屏默认 60dp（范围 40–72），横屏默认 44dp（36–64）。旋转触发 `onCreateInputView` 重建。 | S:549-557, 537-543 | 无 | `Configuration.orientation` |
| 横竖屏 | 条区高度 | 编码行 19dp + 候选行 38dp，横竖屏同高。开启内联编码时是 0 + 42dp。总高恒定，条区三态不变高。 | S:565-568；BV:74 | 无 | 无 |
| 横竖屏 | 挖孔与导航避让 | API30+ 窗口铺进挖孔区，根视图按挖孔和导航栏左右收边。底部用占位 View 避让。首帧取「估值」与「上次持久化真值（横竖分开记）」的较大者。取值变成 0 时压 400ms 再信。 | S:242-248；InputRootView.kt:105-153, 167 | 无 | `WindowInsets`、`WindowMetrics`、`layoutInDisplayCutoutMode` |
| 横竖屏 | 避让方式 | `nav_avoid`：`auto`（默认。有导航栏取导航栏高度；纯手势取 `min(手势区, 16dp)`）、`gesture_none`、`gesture_full`、`none`。 | InputRootView.kt:197-203 | 无 | 同上 |
| 横竖屏 | 留边 | `keyboard_bottom_gap`（默认 0，0–48dp）加在底部占位上。`keyboard_side_gap`（默认 0，0–32）加左右内边距。 | S:1338-1345；InputRootView.kt:45-49 | 无 | 无 |

### C. 条区（候选 / 剪贴板建议 / 工具栏）与展开候选

| 区域 | 功能 | 行为要点 | 安卓实现位置 | 核心 API | 系统依赖 |
|---|---|---|---|---|---|
| 条区 | 三态优先级 | 候选 > 剪贴板建议 > 工具栏。「候选态」判据是「有候选**或**有编码」（零候选的生僻码也停在候选态，保证编码可见）。准备词库时强制工具栏态。 | BV:34, 195-196, 395-426 | `onCandidates` | 无 |
| 条区 | 候选帧更新 | 每帧只用推送帧画编码行。候选另行拉取 `candidateWindow(0, 24)`。帧说 `hasCandidates=false` 则不再拉取。新一轮候选滚动位置归零。 | S:1014-1060, 430；RS:305-327 | `core.candidates` / `core.candidatesWithComments` | 无 |
| 条区 | 编码行 | 左侧是方案短称（`modeLabel`，圆角强调底，没有编码或短称为空时隐藏），中间是编码（16dp，过长时**保留末尾**，按字体 ascent+descent 收字号），右侧页码（`candidate_page_no`，默认关，格式 `页/总页`，总页大于 1 且有编码时才显示）。 | BV:127-170, 409-412 | `onCandidates.modeLabel/preedit/page/totalPages` | 无 |
| 条区 | 内联编码 | `inline_preedit`（默认关）：编码写进宿主组合区，同时去掉编码行。清组合区用 `setComposingText("",1)`，仅当确实写过时才调，否则会删用户选区。占位组合（只含空格 / ZWSP / U+2800）不写进输入框。 | S:1097-1109, 767-778, 1132-1133 | 无 | `setComposingText`、`onUpdateSelection.candidatesStart` |
| 条区 | 候选栏滚动与续取 | 横向拖动加惯性。首项加圆角底块（首选色单独）。分隔线从第 2 项起画。视口右缘距尾不足一屏时请求续取（步长 60，核心单次上限 200）。核心扩容 `rebuilt` 时整份重取并保留滚动位置。 | CB:229-239, 309-316, 341-390；S:1435-1484, 430-440 | `core.candidatesWithComments(offset,limit)` | `OverScroller`、`VelocityTracker` |
| 条区 | 候选显示 | 字号 `candidate_text_sp`（默认 21，15–24）。分隔线 `candidate_divider`（默认开）。编码提示（注释灰字）`candidate_comment`（默认开），字号 0.6×，紧跟字后。分段正文（如「苹(ping)果」，提示段用强调色）。 | S:617, 637-638；CB:489；CandidateText.kt | 设 `session.candidateComments` 后走 `core.candidatesWithComments` | 无 |
| 条区 | 点选 / 拖动判据 | 位移超过 touchSlop 即拖动，不选词。抬手时点在原候选才选，按**绝对下标**选。 | CB:392-451；S:1425 | `core.selectCandidate(idx)` | 无 |
| 条区 | 点选后自动补空格 | 点选走 `selectCandidate`（含自动补空格）。`commitDirect` 里的顶首选走 `selectCandidatePlain`（不补空格）。 | RS:267-275；S:2343 | `core.selectCandidate` / `core.selectCandidatePlain` | 无 |
| 条区 | 工具栏态 | 左端「快捷功能」入口（宫格图标），之后是常驻钉项，中间一格（准备词库 > 展开态下的编码 > 无痕标记），右端尾格（收起键盘；展开时变「返回」）。 | BV:518-526, 286-297, 299-305 | 无 | `requestHideSelf(0)` |
| 条区 | 工具栏钉项 | 键 `toolbar_pins`，出厂 `keyboard,emoji,clipboard,text_edit`，最多 5 个，未知 id 跳过、去重。可选项 11 个：keyboard、clipboard、text_edit、emoji、voice、switch_ime、settings、one_hand、incognito、temp_pinyin、quick_input。语音在没有语音输入法时不摆。临时拼音在码表方案以外的方案里不摆。 | ToolbarItem.kt:127-174；S:1957-1978 | `core.schemas` | `InputMethodManager.enabledInputMethodList` |
| 条区 | 钉项编辑规则 | 加入末尾，满 5 个返回 null 由调用方提示，拖动换位。 | ToolbarPinEdit.kt | 无 | 无 |
| 条区 | 钉项动作 | 钉项按钮：`temp_pinyin` 等于替用户按一下 `` ` ``，`quick_input` 等于按 `;`，用 `KeySource.PHYSICAL` 绕过「触摸 `;` 不是引导键」的开关。有编码先上屏首选。密码框不响应。从快捷面板进入时先收回键盘再执行。 | S:1985-2008, 1980-1983 | `core.press(Char, PHYSICAL)` | 无 |
| 条区 | 工具栏图标 | 图标 21dp（尾箭头 27dp），格宽 49dp，两侧留白 10dp。圆底托 `toolbar_icon_chip`（默认关，直径 34dp）。 | BV:86-92 | 无 | 无 |
| 条区 | 剪贴板建议 | `clip_suggestion`（默认开）。复制新内容后，仅在条区空闲时（`wantsCandidateRow` 为假）显示，点击上屏，右侧关闭钮，**30s 自动消失**。密码框不显示。 | BV:482-500, 76；S:227-229 | 无 | `ClipboardManager.primaryClip` 监听；API33+ 跳过 `IS_SENSITIVE` |
| 条区 | 剪贴板入历史 | 空白、超长（`MAX_TEXT_LEN`，具体值待确认）的不入历史。 | ClipboardStore.kt:71-82 | 无 | 同上 |
| 条区 | 词库准备中提示 | 工具栏中间写「词库准备中…」（强调色）。核心未就绪时显示。切方案超过 300ms 还没完才显示，完成或收到非空编码时清除。 | BV:78, 473-480；S:208-219, 392 | `DeferredSession.onBusyChanged` | Handler |
| 条区 | 无痕标记 | 工具栏中间显示图标加「无痕」。 | BV:215-297 | 无 | 无 |
| 展开候选 | 展开 / 收起 | 候选态尾格下箭头打开展开面板。条区主行强制工具栏态，尾格变「返回」。面板保留条区（`keepsBar=true`）。展开期间在工具栏中间显示编码。 | S:333-339, 2103-2113；BV:449-465；InputWindow.kt:286 | 无 | 无 |
| 展开候选 | 网格 | 4 列。有读法栏时让出一列，变 3 列（读法栏占宽 22%）。预取 3 行。选中即原位返回键盘。候选清空时自动收回键盘。读法栏数据来自 `leadingReadings`（没得选或非全拼时整栏收起）。 | panels/ExpandedCandidatesWindow.kt:48-57；S:1055-1059, 2119-2132 | `core.leadingReadings`、`core.setLeadingReading`、`core.selectCandidate` | 无 |
| 候选长按 | 提示卡 | 长按用 `ViewConfiguration.getLongPressTimeout()`（**系统长按时长，不跟 `long_press_delay`**）。弹卡片：标题是候选，右上「复制」「更多操作 ›」，下方是核心给的各段提示（`sec.title` 为小标题，`inline` 则「标题：行」同行）。无提示的候选（标点）直接给菜单。无可做操作时不放「更多操作」。拆字字根用字根字体。 | S:1358-1379；CB:44-58；CandidateMenuPopup.kt:74-137 | `core.candidateTooltip`、`core.candidateMenu` | `ClipboardManager.setPrimaryClip`（复制）；`HapticFeedbackConstants.LONG_PRESS` |
| 候选长按 | 操作菜单 | 4 列网格，项文案和动作全来自核心（置顶、前移、删除、恢复默认、固定到第 N 等）。「复制」在宿主侧处理（action 为 `copy`）。执行后核心会推新候选，不用刷新。点卡片外只收起，不落到底下的键。 | S:1386-1405；CandidateMenuPopup.kt:40-65, 210-229, 233-264 | `core.candidateMenuRun(index, action)` | `PopupWindow` |
| 候选长按 | 卡片收起时机 | 非 Edits 的 UiEvent（候选一变）、收起键盘、旋转重建都会收起。 | S:1011, 721-722, 251-252 | 无 | 无 |
| 联想 | 联想暂停自动隐藏 | 三个来源：按住条区、展开面板开着、卡片 / 菜单弹着。任一在就暂停，全部结束才通知核心重新计时。只在「有↔无」翻转时调一次。收起键盘时 `clear()`。 | AssocHold.kt:13-30；S:1286-1295, 338, 723 | `core.assocHold(bool)` | 无 |
| 联想 | 联想本体 | 联想候选、5 秒自动收起、下一词表全在核心。宿主只给光标前文（取 32 字）：`onStartInput`、`onUpdateSelection`（`candidatesStart<0` 时）、标点前同步读一次。密码框传空。 | S:680-683, 383, 1176 | `core.setPrecedingText` | `getTextBeforeCursor(32,0)` |
| 联想 | 联想行为开关 | 由核心配置 `mobile.association.*` 控制（见第三节）。宿主不分支。 | S:1170-1175 | `core.press` | 无 |
| 符号页 | 条区放最近符号 | 打开符号页且没在打字时，条区候选行放最近用过的符号，点了直接上屏。没锁定则回键盘，锁定则留在本页。引擎来真候选时撤掉。 | S:2300-2317, 1416-1424, 1015-1017 | 无 | RecentStore |
| 符号页 | 符号锁定 | `symbol_lock`（默认 false，运行时写回）。 | S:2328-2330 | 无 | 无 |

### D. 输入框适配与会话生命周期

| 区域 | 功能 | 行为要点 | 安卓实现位置 | 核心 API | 系统依赖 |
|---|---|---|---|---|---|
| 输入类型 | 密码框直输 | `TYPE_CLASS_TEXT` 加 PASSWORD / VISIBLE_PASSWORD / WEB_PASSWORD。键绕过引擎：`engineKey` 返回 false 后走默认上屏。`onStartInput` 就定下，因为接物理键盘时窗口可能不弹、`onStartInputView` 不来。进入时 `reset`。不读光标前文，不记删除，不弹剪贴板建议，不响应工具栏引导键。 | S:826-834, 579, 841-844, 1169, 681 | `core.keyDown(ESC)` | `EditorInfo.inputType` |
| 输入类型 | 数字 / 电话 / 日期框 | `CLASS_NUMBER`、`CLASS_PHONE`、`CLASS_DATETIME` 自动起手进 NUMBER 层。电话框用固定 `* # + - ( ) , ;`，数字框用可配列表。每次换框重置左列滚动。 | S:846-859 | 无 | 无 |
| 输入类型 | 其余框 | 起手是字母层。URL / 邮箱框没有特殊键盘。 | S:850 | 无 | 无 |
| 回车 | 键面与行为共判 | 回车执行编辑器动作的条件：没有 `IME_FLAG_NO_ENTER_ACTION`，没有 `TYPE_TEXT_FLAG_MULTI_LINE`，且 action 不是 NONE / UNSPECIFIED。键面标签：自定义 `actionLabel` 优先，否则 前往、搜索、发送、下一项、完成、上一项。其它为 null，显示「换行」。 | S:791-818 | 无 | `EditorInfo.imeOptions`、`actionLabel` |
| 回车 | 执行 | 引擎不接时：执行 action 则 `sendDefaultEditorAction(true)`，否则 `commitText("\n")`。有编码时回车由核心上屏编码原文。 | S:1268-1274 | `core.press(Enter)` | `sendDefaultEditorAction` |
| 回车 | 标签时机 | 每次 `onStartInputView` 重新算 `enterLabel`。 | S:635 | 无 | 无 |
| 学习暂停 | 输入框触发 | `IME_FLAG_NO_PERSONALIZED_LEARNING`，或文本 PASSWORD 类，或数字 `NUMBER_VARIATION_PASSWORD`（支付 PIN）。 | LearningPolicy.kt；S:575-576 | `core.setLearningSuspended` | `EditorInfo` |
| 学习暂停 | 手动无痕 | 快捷面板或钉项切换，**只活在服务进程里、不落盘**。暂停时最近表情 / 符号也不记。工具栏显示「无痕」。输入框强制时快捷面板格子置灰（`incognitoForced`）。 | S:2021-2044 | `core.setLearningSuspended` | 无 |
| 自动空格 | 选词后补空格 | `auto_space`（默认开）。补空格和「标点换位」全在核心。宿主只在英文、非 composing、下一个键是 `.,?!;:` 时先同步读一次光标前文。 | S:651, 388-389, 1176 | `core.setAutoSpace`、`core.setPrecedingText` | `getTextBeforeCursor` |
| 触摸快捷输入 | 触摸 `;` 进快捷输入 | `touch_quick_input`（默认关），关闭时触摸的 `;` 不是引导键。 | S:652 | `core.setTouchQuickTrigger` | 无 |
| 组合态清理 | 收键盘 | `onFinishInputView` 调 `abandonComposition`（`core.keyDown(ESC)` 加清内联组合区）。 | S:720-728 | `core.keyDown(ESC)` | 无 |
| 组合态清理 | 点编辑框 | `onViewClicked` 与 `onUpdateEditorToolType` 都清组合。 | S:740-748 | 同上 | 无 |
| 组合态清理 | 换输入框 | `onStartInput`：清 `hasInlineComposition`、删除记录、物理键码集合；重判学习暂停与直输；`focusGained`；报前文。`onFinishInput`：`focusLost`。 | S:570-584, 820-824 | `core.focusGained`、`core.focusLost` | 无 |
| 切换 | 切方案 / 中英前收尾 | 有编码时：全键盘等价按回车（上屏字母原文）；九宫格直接清掉（缓冲是数字，无意义）。 | S:895-898, 1497, 1690 | `core.press(Enter)` / `core.keyDown(ESC)` | 无 |
| 切换 | 中英键 | 在中文方案与英文方案之间切。英文回中文的目标优先级：引擎当前报的非英文方案 > 持久化 `last_chinese_schema` > `pinyin`。没有英文方案则退回 `EngineCmd.English`（系统英文模式，字母直出）。 | S:1494-1518 | `core.runCommand(SelectSchema / English)`、`core.schemas` | SharedPreferences `ime_state` |
| 切换 | 切走前中文方案记忆 | 切方案或选英文时记下切走前的中文方案 id。 | S:1515, 1683-1688 | 无 | 同上 |
| 切换 | 系统子类型同步 | API34+ 把每个方案注册为附加子类型（标签是方案名，英文 `en_US`，其余 `zh_CN`）并同步当前子类型。用户在系统切换器里选了方案就切过去。冷启动**不**按系统子类型改方案，以引擎记住的为准。自同步回调有防回环。引擎还没报到位期间（最多 15s）不拿旧状态回写系统。 | SchemaSubtypes.kt:68-104；S:1538-1579 | `core.schemas`、`core.runCommand(SelectSchema)` | `InputMethodManager.setAdditionalInputMethodSubtypes`、`setExplicitlyEnabledInputMethodSubtypes`、`switchInputMethod`、`onCurrentInputMethodSubtypeChanged` |
| 首次使用 | 方案卡片 | 第一次在 `CLASS_TEXT` 且非密码、非学习暂停的输入框弹键盘时，弹「选一个输入方案（以后长按中英键随时换）」，**点外面不收**。卡片真弹出来才记已弹（`first_pick_shown`），核心未就绪时不弹，就绪回调再试。 | S:1619-1634, 1630 | `core.schemas` | SharedPreferences `ime_onboarding` |
| 物理键盘 | 映射 | 空格、回车（含小键盘）、退格；其余取 `getUnicodeChar(metaState)`，只收 0x21–0x7E：`a-z` 为 Text，`A-Z` 为 Text(小写) 且 shifted=true，其它可见 ASCII 为 Text。带 Ctrl / Alt / Meta 一律不接。 | HardwareKeys.kt:26-41 | `core.press(..., KeySource.PHYSICAL)` | `KeyEvent` |
| 物理键盘 | Esc | composing 时放弃组合并吃掉，否则交回系统。 | S:521-525 | `core.keyDown(ESC)` | 无 |
| 物理键盘 | 吃键配对 | 引擎吃掉的按下键，抬起和重复也吃掉。 | S:497-534 | 无 | 无 |
| 物理键盘 | 不可见时 | 输入法完全不可见（软键盘被收起且不在只露条区模式）时按键原样给应用。 | S:520 | 无 | 无 |
| 物理键盘 | 只露条区模式 | 接了物理键盘且系统「使用实体键盘时显示虚拟键盘」关着时，窗口始终「显示」，只在 composing 时露出条区（`updateInputViewShown`），键盘面板收起。Back 键在空闲时让给系统。 | S:464-490, 500, 1033 | 无 | `super.onEvaluateInputViewShown()`、`onShowInputRequested` |
| 物理键盘 | 选项显隐 | 设置项 `show_hardware_options`（默认关）控制设置页是否露出实体键盘专属项，对键盘行为无影响。 | settings_manifest | 无 | 无 |
| 文本编辑 | 文本编辑面板动作 | 全选、剪切、复制、粘贴走 `performContextMenuAction`。撤销 / 重做发 Ctrl+Z 与 Ctrl+Shift+Z。方向 / 行首行尾 / 选择模式基于 `getExtractedText` + `setSelection`，**不发带 Shift 的方向键**。拿不到 ExtractedText 时退回方向键。选择模式用锚点加焦点端，增量按代理对对齐。 | S:2153-2253, 1892-1900 | 无 | `performContextMenuAction`、`getExtractedText`、`sendKeyEvent` |
| 文本编辑 | 编辑动作前置 | 撤销 / 重做前有编码就先放弃编码。 | S:1893 | `core.keyDown(ESC)` | 无 |
| 编辑指令 | 引擎编辑指令流 | `Commit`→`commitText(text,1)`；`SetComposition`→内联编码 `setComposingText`（仅开了内联）；`DeleteBackward`→`deleteSurroundingTextInCodePoints(n,0)`；`ReplaceBackward`→删加提交；`MoveCursor`→`getExtractedText` 算绝对位置再 `setSelection`。整批包在 `begin/endBatchEdit`。 | S:1084-1147 | `core.press` 返回 ops | `InputConnection` |
| 编辑指令 | 直出上屏 | 数字键盘、符号页、表情、副字符里的 Commit 键不经引擎。有编码时先顶首选（有候选用 `selectCandidatePlain(0)`，没候选等价回车上屏原文），再提交字符。 | S:2339-2349 | `core.selectCandidatePlain(0)`、`core.press(Enter)` | `commitText` |
| 删除撤销 | 删除记录 | 单删和连删合并成一条（紧挨着时），扩选删、删光标前、清空各记一条（清空记前后两段）。有编码、密码框、引擎顺带写了字（回退替换等）都不记。恢复前核对光标仍在恢复点，不在就作废。`onUpdateSelection` 异步，挂起记录 1s 超时丢弃。 | DU:57-133；S:1834-1867 | 无 | `getSurroundingText`（API31+）/ `getExtractedText`、`onUpdateSelection` |
| 删除撤销 | 作废时机 | 输入任何字符（Text、Commit、Space、Enter）、换输入框、上屏、引擎回退替换时作废。 | S:1216-1220, 573, 1095, 1118, 2340 | 无 | 无 |
| 外部键 | 系统输入法选择器 | 用 `showInputMethodPicker`，不用盲切。 | S:2014-2016 | 无 | `InputMethodManager` |
| 外部键 | 语音输入 | 转发给系统里带 `voice` 子类型的已启用输入法，说完系统切回。没有则 Toast「没有可用的语音输入法」。 | S:2050-2080 | 无 | `InputMethodManager`、Toast |
| 外部键 | 设置页入口 | `NEW_TASK`，需要定位页时加 `CLEAR_TASK`。同时收起键盘。 | S:2090-2101 | 无 | `startActivity` |

### E. 皮肤与外观如何作用于键盘

| 区域 | 功能 | 行为要点 | 安卓实现位置 | 核心 API | 系统依赖 |
|---|---|---|---|---|---|
| 皮肤 | 调色板 | 视图构造时取色，不监听变化。深浅色、旋转、皮肤改变时**整个输入视图重建**。`skinStore.activate()` 按文件戳判断，没变几乎零开销。 | Palette.kt:84-126；S:239-262, 586-616 | 无 | `Configuration.uiMode`、`Resources.getSystem()` |
| 皮肤 | 主题 | `theme`：`system`（默认）、`light`、`dark`。跟随系统读系统全局配置。 | S:257, 609；Palette.kt:116-126 | 无 | 同上 |
| 皮肤 | 重建判据 | 回到键盘时比较：覆盖图标变了、调色板实例变了、行高变了、几何变了、条区高度变了，任一成立就 `setInputView(onCreateInputView())`。 | S:608-616 | 无 | 无 |
| 皮肤 | 调色板槽位 | 15 个基础槽加 13 个可省略槽（带回退链）加 `keyBorder`、`keyShadow`、`scrim`（缺省 0，即不画）。 | Palette.kt:18-82；SkinParser.kt:48-62 | 无 | 无 |
| 皮肤 | 几何 | 皮肤 + 用户外观旋钮。字段：keyGapHalfDp 2.7、edgePadDp 3.4、keyRadiusDp 8、keyHeightDp 51、rowGapDp 9、padTopDp 0、swipeActivateDp 16、swipeThresholdDp 40、cursorStepDp 12、barPreeditDp 19、barMainRowDp 38、labelScale 1、rowGapFixed false。 | SkinRuntime.kt:86-109；KL:131-215 | 无 | 无 |
| 皮肤 | 几何字段实际生效范围 | 手势起算 / 阈值 / 步进在 `KeyboardView` 里取的是 `KeyboardDimens` 常量（16 / 40 / 12dp），不读 geometry 里同名字段。条区高度由 `barDims()` 固定写入。 | KV:332-334；S:537-543, 565-568 | 无 | 无 |
| 皮肤 | 立体键与描边 | `keyShadow`（偏移 1dp）和 `keyBorder`（1dp 线宽）不为 0 才画。 | KV:774-786 | 无 | 无 |
| 皮肤 | 图标覆盖 | 用户目录 `mobile/icons/` 下同名 SVG 覆盖内置图标。变化时清缓存并重建视图。 | S:177, 606-608；IconSet.kt | 无 | `AssetManager` |
| 皮肤 | 随包皮肤 | `graphite`、`mint`、`paper`、`sakura`。 | assets/data/skins | 无 | 无 |

## 二、行为里容易被移植漏掉的细节

1. **中英键不能用 `chineseMode` 判据。** 英文在本端是一个方案，`SelectSchema` 会把 `chinese_mode` 设回 true。必须用引擎推的 `latinInput`，也不能用 `modeLabel`（用户可配的显示文案）。键面「中 / 英」高亮、字母大小写、合一键输出哪个标点，都由 `latinInput` 决定。(S:152-163；KV:146-156)
2. **刚装好时键面标点形态的初值。** `chinesePunct` 初值必须是 true。核心就绪后不会主动推初始状态，初值 false 会让逗号键显示成半角 `,`。`refreshSchemaKeys` 要在**核心就绪、每次弹键盘、每次 Status 推送**三处都调一次。(KV:124-135；S:869-888, 198-203)
3. **「核心未就绪」是正常态。** 核心异步构造，期间 `keyPressed` 返回 false，字母直接上屏。条区工具栏中间写「词库准备中…」。切方案超过 300ms 才提示，避免每次闪一下。(S:186-192, 206-219, 392)
4. **收键盘即清组合**，不只是换输入框：`onFinishInputView`、点编辑框（`onViewClicked`）、`onUpdateEditorToolType` 都要清。否则下次弹键盘，旧编码会被拼进新按键。(S:714-748)
5. **旋转重建不走 `onFinishInputView`。** 重建时要主动收掉候选菜单和方案卡片。(S:249-252)
6. **内联编码的清理有三条规则。** 有内联组合区时用 `setComposingText("",1)` 删掉；没有时什么都不做，否则会删用户选区；不能用 `finishComposingText` 代替，它只去下划线，码会留成正文。(S:759-778)
7. **退格键与引擎。** 退格先交引擎（`press(Backspace)`），引擎不接才发 DEL。有编码时退格删的是编码，不记入删除撤销。面板里的退格键有编码时同样先交引擎。(S:1213, 1266, 1788-1791)
8. **退格手势有编码时不动正文。** 扩选直接 return；抬手、上滑、清空全部变成「清编码」。(S:1743-1783, 1812-1816)
9. **退格上滑的两个选项。** 左格（垃圾桶）清空整个输入框（前 + 后，各最多 100000 字）。右格删光标前全部，保留光标后的内容。一方没有用到的情况下，光标后的文本要一并读取以便撤销恢复。(S:1766-1827, 380)
10. **删除恢复必须核对光标。** 恢复时同步读一次选区交给 `take` 核对，不在恢复点就作废，防止把旧内容插到别处。恢复用 `commitText(after, 0)` 让光标停在两段之间。(DU:105-110；S:1873-1883)
11. **候选长按用系统时长，键盘长按用设置。** 候选栏用 `ViewConfiguration.getLongPressTimeout()`，键盘长按和退格连删用 `long_press_delay`（200/300/450，默认 300）。(CB:405；KV:1023)
12. **九宫格切换前直接清编码。** 全键盘是「上屏字母原文」，九宫格是 `reset`（缓冲是数字，上屏无意义）。(S:895-898)
13. **`setKeypad` 只在值变化时下发**，因为下发会清掉正在组的编码。方案设置里关了九宫格要撤掉记着的布局，但只认配置里确定的「关」，核心忙时不能把刚选的九宫格撤掉。(S:900-902, 962-969)
14. **九宫格标点列在打字时换成拼音读法**，不打字回标点。读法栏用 `leadingReadings`，每次候选更新都重拉。(S:993-998)
15. **九宫格的 `@#` 符号条状态必须复位。** `symbolHistoryInBar` 和 `t9SymbolsInBar` 在引擎来真候选时清掉。符号页开着时在条区放最近符号，收起时还原。(S:1015-1017, 1233, 2300-2317)
16. **字母键气泡的符号取当前模式的副字符**（中英不同）。上滑出的 `”` 等非 ASCII 字符不走引擎，用 Commit，且有编码时先顶首选。(KL:111-116；KV:1524-1528)
17. **长按触发后抬手不补单击**，字符气泡弹出过（含手指下滑取消）同样不补。功能键长按（中英键、空格）置 `longPressFired` 防止「长按开面板」连带触发一次「点击切模式」。(KV:1143-1148, 516)
18. **第二指落在左列符号区要忽略**，否则按键位找会命中同行最近的数字键打错字。(KV:959-965)
19. **自动大写只撤回自己给的那次。** `autoShifted` 标记区分用户手按的 ⇧。用户按 ⇧ 时清标记。`setLayer` 换层时清掉 shifted、shiftLocked、autoShifted。(KV:1292-1306, 1317-1319)
20. **回车标签与行为共用同一个判据**，避免出现「键面写『下一项』实际换行」。多行框和 `IME_FLAG_NO_ENTER_ACTION` 优先于 action。(S:806-818)
21. **学习暂停与「物理按键来源」。** 手动无痕不落盘，进程重启回到正常。工具栏钉项（临时拼音 / 快捷输入）必须用 `KeySource.PHYSICAL` 发键。(S:2023-2027, 2006-2007)
22. **联想暂停是三个来源的集合。** 任一在就暂停，全部结束才通知核心重新计满。收键盘时必须 `clear()`，因为视图被拆掉收不到抬起。(AssocHold.kt:13-30；S:723)
23. **方案卡片与候选菜单是两个字段。** 候选一变要收候选菜单，但不能连带收首次使用的方案卡片，否则键盘刚弹出那一下的状态推送就把它收掉了。(S:1297-1302)
24. **移动光标一律先取绝对选区再 `setSelection`**，取不到才退回方向键；文本编辑面板的选择也不发带 Shift 的方向键，因为多数编辑器不理会输入法合成的 meta。(S:1136-1147, 2143-2151)

## 三、配置键全集与补充字段

### 3.1 `ui.android.*`（键盘读取的，来自 `settings_manifest.toml` 与代码）

| 键 | 默认 | 作用 | 读取位置 |
|---|---|---|---|
| `theme` | `system` | 调色板：system / light / dark | S:257, 609 |
| `row_height_portrait` | 60 | 竖屏键行高 dp（40–72） | S:553 |
| `row_height_landscape` | 44 | 横屏键行高 dp（36–64） | S:555 |
| `keyboard_bottom_gap` | 0 | 底部额外留空 dp（0–48） | S:1342 |
| `keyboard_side_gap` | 0 | 左右留边 dp（0–32） | S:1343 |
| `nav_avoid` | `auto` | 导航避让：auto / gesture_none / gesture_full / none | S:259, 1340 |
| `one_hand` | `off` | 单手：off / left / right | S:358, 1311 |
| `one_hand_last` | 空 | 上次用的一侧，开关键回到它（空则右） | S:375, 1335 |
| `bottom_row` | `split` | 字母页底行：split / sym / merge | S:304 |
| `number_page` | `pad9` | 「123」先进九宫数字页还是全键盘数字页 | S:305, 642 |
| `keymap_preset` | `default` | 出厂键位预设：default / cn_marks / cn_brackets / edit_swipe_down | S:172 |
| `second_candidate_swipe` | false | 空格上滑选第二候选 | S:310 |
| `third_candidate_swipe` | false | 中英键上滑选第三候选 | S:311 |
| `show_swipe_hints` | true | 字母键画上滑角标 | S:634 |
| `gesture_swipe_symbols` | true | 字母键上滑 / 下滑出符号 | S:633 |
| `gesture_space_cursor` | true | 空格横滑移光标 | S:630 |
| `gesture_backspace_select` | true | 退格滑动手势（扩选 / 清空 / 恢复） | S:624 |
| `space_long_press` | `none` | 长按空格：none / switch_ime / voice | S:631, 1596 |
| `long_press_delay` | 300 | 长按起始延迟 ms（200/300/450），键盘长按和退格连删共用 | S:625 |
| `haptic` | true | 按键振动开关 | S:622 |
| `haptic_strength` | 30 | 振动强度（5–100） | S:623 |
| `sound` | false | 按键音 | S:627 |
| `key_preview` | false | 按键预览气泡 | S:628 |
| `candidate_text_sp` | 21 | 候选字号 sp（15–24） | S:637 |
| `candidate_divider` | true | 候选分隔线 | S:638 |
| `candidate_comment` | true | 候选编码提示（注释灰字） | S:617 |
| `candidate_page_no` | false | 编码行右侧页码 | S:639 |
| `inline_preedit` | false | 编码写进输入框，同时去掉编码行 | S:566, 649 |
| `toolbar_icon_chip` | false | 工具栏图标圆底 | S:640 |
| `toolbar_pins` | `keyboard,emoji,clipboard,text_edit` | 工具栏常驻项，最多 5 个 | ToolbarItem.kt:154-160 |
| `clip_suggestion` | true | 复制后候选条显示粘贴建议 | S:648 |
| `auto_cap` | true | 句首自动大写 | S:650 |
| `auto_space` | true | 英文选词后补空格（核心做） | S:651 |
| `touch_quick_input` | false | 触摸 `;` 进快捷输入 | S:652 |
| `symbol_lock` | false | 符号页锁定 | S:2328-2330 |
| `number_side_symbols` | 无（键不存在为出厂列表） | 数字键盘左列符号，`\n` 分隔 | NumberSideSymbols.kt:129 |
| `t9.side_symbols` | 无（键不存在为出厂列表） | 九宫格拼音左列标点 | T9SideSymbols.kt:247 |
| `t9.side_readings` | true | 九宫格打字时左栏列拼音读法 | S:361, 995 |
| `t9.enabled_schemas` / `t9.disabled_schemas` | 空 | 方案是否提供九宫格；两份都没有时按类型默认（全拼开，双拼关） | T9Availability.kt:203-204 |
| `hidden_schemas` | 空 | 手机上隐藏的方案 id | S:947（`HiddenSchemas.KEY`） |
| `show_hardware_options` | false | 设置页是否露出实体键盘项 | settings_manifest |
| `update_*` | - | 与键盘无关（`update_auto_check`、`update_channel`、`update_last_check`） | - |

### 3.2 影响键盘行为的其它配置

- `statePrefs`（SharedPreferences `ime_state`）：`t9_schemas`（用九宫格布局的方案集合）、`last_chinese_schema`（切英文前的中文方案）。**不是配置文件**，移植需另外存。(S:364, 406, 1582)
- `ime_onboarding`：`first_pick_shown`，首次方案卡片是否弹过。(S:412, 1636)
- `ime_insets`：`bottom_portrait`、`bottom_landscape`，导航避让的上次真值。(InputRootView.kt:225-233)
- `ui.labels`（方案短称，用户可配）：只用于显示，不参与判断。(KV:140-144)
- `mobile.association.*`（核心读取，键盘不分支）：`kind=smart`、`mode=continuous`、`punct=true`、`space_commits=false`（空格出空格并收起联想）、`select_keys_commit=false`（`;` `'` 不选联想）、`enter_cancels_only=false`、`backspace_cancels_only=false`（回车和退格透传给宿主）。另有 `input.association.max_count`。
- 标点、配对相关：`input.default.chinese_punct`、`input.punct.smart_after_digit`、`input.punct.smart_after_latin`、`input.auto_pair.*`、`input.symbol.english_punct_mode`（均由核心 `press` 处理，键盘只负责传 ASCII）。
- 核心触发的 UI 事件：`onCandidates`、`onHideCandidates`（等同「composing=false，无候选」）、`onStatus`（`chineseMode`、`iconLabel`、`latinInput`、`fullWidth`、`chinesePunct`、`s2tEnabled`、`s2tShown`）、`onToast`（用系统 Toast 显示）。(RS:91-127)

### 3.3 布局 TOML 字段（`layouts/*.toml`）

- `[meta]`：`id`、`name`。
- `[[rows]]`：简写 `keys="..."`，配 `swipe="..."`（位置对齐的上滑副字符）；或显式 `key=[{...}]`。
- 键对象字段：`spacer`（占位权重）、`label`、`text`（经引擎）、`commit`（原样上屏）、`chars`（批量字符键）、`keypad`（九宫格编码键）、`action`（shift / backspace / enter / space / switch_symbols / switch_lang / emoji / symbol_page / number_pad / clear_input）、`accent`、`special`（功能键缺省灰，空格缺省白）、`row_span`、`width`、`swipe_up`、`long_press`、`long_press_initial`、`en_text`、`en_swipe_up`、`id`。
- 注意：布局 TOML 里 `text` 与 `commit` 的 `en_text` 只对 Text 键有 `en_swipe_up`；字母键写 `swipe` 简写就不能再单独写 `en_swipe_up`，需要显式键对象。`long_press` 在字母键上不读，气泡由 `popupChars` 生成。
- `system.softkeyboard.toml` 是**电脑端**软键盘符号面配置（`pages`、`rows`、`rows_shift`、`keys`、`send_keys`），安卓键盘代码里没有引用，不属于本范围（已 grep 确认 `java/` 下无引用）。

## 四、待确认与代码里的小疑点

1. `ClipboardStore.MAX_TEXT_LEN` 的具体值，我没有读到。
2. `SkinGeometry.swipeActivateDp / swipeThresholdDp / cursorStepDp / barPreeditDp / barMainRowDp` 虽然在皮肤数据里存在，但 `KeyboardView` 用的是 `KeyboardDimens` 的常量（16 / 40 / 12），条区高度由 `barDims()` 固定写入。是否有意如此、皮肤是否应能改，待确认。
3. 中文模式下「Shift + 字母」是否由核心走「宿主直输大写」，只在 `HardwareKeys` 注释里提到，核心 `press` 里的具体逻辑我没有读。
4. 核心 `keyDown(ESC)` 的确切语义（`reset` 即用它）取决于核心，这里只能从调用方推断为「放弃当前组合」。
5. `BackspaceGesture` 的气泡位置（下沿高出指尖 40dp、顶到屏幕上沿停住）和视觉常量（`CELL_DP=52`、`CELL_H_DP=56`、`RADIUS_DP=14`、`INSET_DP=3`）见 BG:358-364，移植时按此还原即可，视觉细节我没有逐一对照。
6. 面板窗口（快捷面板、键盘选择、剪贴板、表情、符号页）只读到与键盘/条区交接的部分，面板内部行为未覆盖。

主要文件的绝对路径：
- `../WindInputAndroid/app/src/main/java/com/windinput/ime/service/WindInputImeService.kt`
- `../WindInputAndroid/app/src/main/java/com/windinput/ime/keyboard/KeyboardView.kt`
- `../WindInputAndroid/app/src/main/java/com/windinput/ime/keyboard/BarView.kt`
- `../WindInputAndroid/app/src/main/java/com/windinput/ime/keyboard/CandidateBarView.kt`
- `../WindInputAndroid/app/src/main/java/com/windinput/ime/keyboard/BackspaceGestureMachine.kt`
- `../WindInputAndroid/app/src/main/java/com/windinput/ime/core/RustSession.kt`
- `../WindInputAndroid/app/src/main/assets/data/layouts/qwerty.toml`
- `../WindInputAndroid/app/src/main/assets/data/settings_manifest.toml`
