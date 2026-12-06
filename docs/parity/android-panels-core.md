<!-- 安卓侧功能清单：读 WindInputAndroid b4a588a 代码整理（2026-12-06），行号以该提交为准。仅作对照参考，以安卓代码为准。 -->

以下全部来自读代码，未改任何文件。行号取自当前工作区，我没有逐行再核对。

### 0. 先说三个会影响对照的事实
- **表情面板数据写死在 Kotlin 里**（`EmojiData.kt:8-90`），不读 `assets/data/emoji/*`。这个目录（`emoji_category.txt`、`emoji_word.txt`、`frost_emoji.txt`、`frost_others.txt`）是核心的「打词出表情候选」数据，不属于面板。
- `assets/data/system.quick.toml`、`system.phrases.toml`、`system.softkeyboard.toml`、`assoc/assoc_bigram.txt` 都是核心读的数据。Kotlin 只在 `onKeyPhrase` 里通过 `core.phrases()` 间接用到短语。
- `symbol_pages.toml` 文件头的注释写着路径 `filesDir/user/...`，是过时的。代码实际是 `mobile/symbol_pages.toml`（用户层）优先，`filesDir/data/symbol_pages.toml`（出厂层）兜底。`UserConfig.kt` 的类注释写 `keyboard/config.toml` 也是旧的，实际文件是 `mobile/keyboard.toml`。

---

## 1. 功能清单

文件均在 `app/src/main/java/com/windinput/ime/` 下。简写：panels = `panels/`，core = `core/`，svc = `service/WindInputImeService.kt`。

| 区域 | 功能 | 行为要点 | 安卓实现位置 | 核心 API | 安卓系统依赖 |
|---|---|---|---|---|---|
| 面板框架 | 面板脚手架 | 顶栏高度等于条区高度，左 52dp 返回箭头，标题 15sp，右侧依次是文字按钮、可选退格键、自定义控件。内容区占满剩余高度。面板总高等于条区加键盘 4 行，所以切换时输入法窗口高度不变。 | panels/PanelScaffold.kt:31-166 | 无 | View |
| 面板框架 | 窗口管理 | 同一时刻只有一个窗口附着，非键盘窗口关闭后一律回键盘。`keepsBar=true` 的窗口（符号页、展开候选）保留条区，其余面板打开时条区隐藏。 | keyboard/InputWindow.kt:25,57-79；svc:326-340 | 无 | View |
| 面板入口 | 各面板的打开方式 | 工具栏常驻项、快捷面板格子、键盘上的表情键和符号键都能打开对应面板。keymap 功能 `clipboard` 也可打开剪贴板。 | svc:1907,1920-1927,1987-1990,1191,1240-1244 | 无 | 无 |
| 快捷面板 | 4 列图标格子 | 标题「快捷功能」，顶栏右侧按钮在「编辑工具栏」和「完成」间切换。格子顺序固定：中文标点、全角、简入繁出（仅 `s2tShown==true` 时显示）、无痕、临时拼音（仅码表方案）、快捷输入、键盘、表情、剪贴板、文本编辑、语音输入（仅系统有 voice 输入法时显示）、切换输入法、单手、设置。 | panels/QuickPanelWindow.kt:89-106,255-314 | 无（命令见下） | 无 |
| 快捷面板 | 开关格选中态 | 中文标点和全角的选中态取引擎推送的 Status。引擎没推送时，标点默认亮、全角默认灭。简繁格在状态到达前不显示，避免首次格数跳变。无痕格取本端状态。 | QuickPanelWindow.kt:275-293；core/ImeSession.kt:65-74 | `runCommand(TogglePunct/ToggleWidth/ToggleS2t)`；`onStatus` 回调 | 无 |
| 快捷面板 | 无痕格 | 手动无痕只在服务存活期内有效，不落盘。输入框强制无痕时，格子显示「无痕·本框」且恒为选中，手动关不掉。 | QuickPanelWindow.kt:289-293；svc:2021-2046 | `setLearningSuspended` | 无 |
| 快捷面板 | 编辑工具栏 | 编辑时顶部出现预览行，有 `MAX_PINS=5` 个槽，空槽画虚线。能常驻的格子右上角显示 ＋（未常驻）或 ✓（已常驻）。预览项按住拖动换位，抬手才保存，右上角 ⊖ 移除。不能常驻的格子透明度 0.35 且点了无效。已满 5 个再加时，提示行改为「工具栏最多 5 个，先移除一个」。离开面板自动退出编辑态。 | QuickPanelWindow.kt:190-229,320-441,470-483 | 无 | UserConfig |
| 快捷面板 | 格子高度 | 高度按行数自适应，范围 40~64dp，编辑态下限 54dp，放不下就滚动。 | QuickPanelWindow.kt:490-498 | 无 | 无 |
| 工具栏 | 常驻项配置 | 可选项共 11 个（`ToolbarItem`）。默认 `keyboard,emoji,clipboard,text_edit`。解析时未知 id 跳过、去重、截到 5 个。实际摆出时过滤：没有语音输入法就不摆语音，非码表方案不摆临时拼音。 | keyboard/ToolbarItem.kt:15-58；svc:1969-1983 | 无 | keyboard.toml 键 `ui.android.toolbar_pins` |
| 工具栏 | 临时拼音和快捷输入 | 点击等于替用户按一下引导键，临时拼音发 `` ` ``，快捷输入发 `;`，都用 PHYSICAL 来源绕过「触摸 `;` 不是引导键」的开关。有编码时先上屏再发键。码表方案判据：方案 id 不在 {pinyin, shuangpin, english}，且当前不是 latin 输入。 | svc:2000-2006,1996-1999 | `press(Char, PHYSICAL)`、`schemas()` | 无 |
| 键盘选择面板 | 格子列表 | 4 列，格高 76dp。顺序为：中文方案按方案列表顺序，然后英文方案（id=`english`，排在中文方案之后），然后「英文直输」（徽章「A」），最后「键盘管理」（设置图标）。能用九宫格的方案（全拼、纯字母双拼）紧跟一格九宫格，徽章「九」。 | panels/KeyboardChoices.kt:88-109；KeyboardSelectWindow.kt:177-242 | `schemas()`、`keypadSupported(id)` | 无 |
| 键盘选择面板 | 标签与徽章规则 | 拼音标签「全键盘拼音」、徽章「拼」。双拼标签「双拼键盘」、徽章「双」。英文方案徽章「英」。id 以 `wubi` 开头的标签为「方案名+键盘」，徽章取名字首字。其余标签用方案名，徽章取首字。九宫格标签：拼音「九宫格拼音」，双拼「九宫格双拼」，其他「方案名九宫格」。 | KeyboardChoices.kt:46-80,114-120 | 无 | 无 |
| 键盘选择面板 | 选中态 | 中文模式下看「方案 active 且布局一致」。布局一致指该方案是否在「记着用九宫格的方案」集合里且支持九宫格。引擎处于英文模式（含密码框强制英文）时只高亮「英文直输」。读屏描述选中格为 `标签·当前`。 | KeyboardChoices.kt:97-107；KeyboardSelectWindow.kt:286 | `onStatus.chineseMode` | 无 |
| 键盘选择面板 | 点击行为 | 点方案格切方案并回键盘，点英文直输发 English 命令并回键盘，点键盘管理打开设置的「方案」页（不回键盘）。切方案走与中英键长按相同的路径，会记下切走前的中文方案。 | KeyboardSelectWindow.kt:244-256；svc:1923-1944 | `runCommand(SelectSchema(idx)/English)`、`setKeypad` | prefs `ime_state` |
| 键盘选择面板 | 方案隐藏 | `ui.android.hidden_schemas` 是逗号分隔的方案 id，只影响手机上的两处列表（设置页方案列表、键盘切换列表），不改核心配置。当前激活的方案即使被隐藏也显示。拖动排序时隐藏项留在原位，可见项按新序回填。 | core/HiddenSchemas.kt:12-32；svc:946-947,1918 | 无 | keyboard.toml |
| 展开候选面板 | 网格 | 4 列，每格高 46dp，字号 18sp。有「读法栏」时变 3 列，栏宽为屏宽的 22%。保留条区，视图高度只取键盘 4 行。选中即上屏并回键盘。候选清空时若停在此面板则自动回键盘。 | panels/ExpandedCandidatesWindow.kt:30-167；svc:2103-2111,2131-2136,1070-1074 | `candidateSelected(idx)` | 无 |
| 展开候选面板 | 分段加载 | 候选栏每次按键预取 24 条（`CANDIDATE_PREFETCH`）。滚到距底部 3 行内时续取，步长 60（`CANDIDATE_CHUNK`），`loadingMore` 防重复请求。核心单次窗口上限 200。`rebuilt=true` 时整份按 200 一段重取并原地替换，不回顶部。新一轮候选才回顶部。续取用 `notifyItemRangeInserted`，不整体刷新。 | ExpandedCandidatesWindow.kt:56-57,74-108,117-130；svc:425-440,1022-1025,1434-1470 | `candidateWindow`（`candidates` / `candidatesWithComments`） | 无 |
| 展开候选面板 | 读法栏 | 显示首单元的几种读法，每行 46dp、17sp，选中项高亮。点击后候选按该读法重算，编码不变。没得选（非全拼或只有一种读法）时整栏隐藏。展开时拉一次，展开期间每次候选帧到达再拉。 | ExpandedCandidatesWindow.kt:133-208；svc:2115-2124 | `leadingReadings()`、`setLeadingReading(head, origLen)` | 无 |
| 展开候选面板 | 候选渲染 | 注释灰字跟在正文后，字号 0.6 倍。提示段（正确拼音）与正文同字号，只换色，用 `CandidateText.isHint` 和 `hintColor` 判断。长按弹候选菜单。 | ExpandedCandidatesWindow.kt:260-295 | `candidateMenu`、`candidateTooltip`、`candidateMenuRun` | SpannableString |
| 分类符号页 | 版面 | 保留条区，高度等于键盘高度。上方 3 行 10 列的符号网格（`COLUMNS=10`、`GRID_ROWS=3`），可上下滚。底行从左到右：返回（占 1.35 个单位）、横滑分类 tab、锁定键（1 个单位）、退格（1.4 个单位）。 | panels/SymbolWindow.kt:62-65,91-190 | 无 | View |
| 分类符号页 | 分类顺序 | 第一个 tab 是固定的「常用」，共 48 个符号，写死在代码里。后面是 `symbol_pages.toml` 的分类：中、英、括号、货币、数学、序号、拼音、日文、希腊、箭头、特殊（11 类）。符号用空白分隔，一项可含多个字符（如「……」）。读不到文件时只剩「常用」。 | SymbolWindow.kt:65-75；SymbolPages.kt:14-56；assets/data/symbol_pages.toml | 无 | 文件、tomlj |
| 分类符号页 | 点符号 | 原样上屏，不经引擎，有编码时先顶首选。点完回到进来前的那一层（123 层或数字键盘），锁定时停在本页。 | SymbolWindow.kt:83-88；svc:2286-2296,2325 | `candidateSelected(0, autoSpace=false)`；无候选时 `keyPressed(Enter)` | 无 |
| 分类符号页 | 锁定键 | 锁定后点完符号不退出。状态持久化到 `ui.android.symbol_lock`，默认 false。 | SymbolWindow.kt:163-177；svc:2328-2330 | 无 | keyboard.toml |
| 分类符号页 | 最近符号 | 容量 40（`RecentStore` 默认值），最新在前、同项去重。**不在符号页内显示**：符号页打开且没在打字时，最近符号被放进条区候选行（点了直接上屏）。点最近符号后与点格子一致，没锁定就退回键盘。打字中不显示。记录只写不刷，避免格子在手指下移位。无痕时暂停记录。 | SymbolWindow.kt:67-70,84-86；svc:2297-2319,1405-1420 | 无 | SharedPreferences `recent_symbol` |
| 分类符号页 | 滚动指示 | 右缘 3dp 细条。打开面板或换分类时先亮 1500ms，滑动时常亮，停手后留 800ms，淡出 300ms，不可滚时不画。 | panels/ScrollThumb.kt:428-497；SymbolWindow.kt:207 | 无 | Canvas |
| 表情面板 | 分类 | 8 个分类 tab，各类约 60~100 个 emoji：😀(100) 👋(60) 🐱(88) 🍔(100) ⚽(81) 🚗(100) 💡(100) ❤️(100)。最前面再加一个「最近」tab（时钟矢量图标）。网格 8 列，格高 44dp，字号 24sp。 | panels/EmojiData.kt:8-90；EmojiWindow.kt:414-417,427-478 | 无 | 无 |
| 表情面板 | 最近使用 | 容量 40，LRU，去重后置首。进入面板时，有最近记录就默认显示「最近」，否则显示第一个分类。切 tab 时网格回顶，当前 tab 加粗并高亮。点击即上屏并记录。无痕时不记。 | EmojiWindow.kt:422-425,480-503；svc:2272-2275 | 有编码时先 `candidateSelected(0,false)` | SharedPreferences `recent_emoji` |
| 表情面板 | 退格 | 顶栏右侧有退格键，接统一的退格手势：单击、连删、扩选、上滑删除。长按延迟取 `ui.android.long_press_delay`，默认 300ms。单删发 `KEYCODE_DEL`。 | EmojiWindow.kt:471-477；svc:2348-2354,117 | 无 | InputConnection |
| 剪贴板面板 | 列表 | 标题「剪贴板」，顶栏右侧「清空」。每行：文本（最多 2 行，末尾省略）、置顶图钮、删除图钮，按钮 44dp。空列表提示「复制的内容会出现在这里」。 | panels/ClipboardWindow.kt:185-275 | 无 | View |
| 剪贴板面板 | 排序 | 置顶项在前，同组内时间新的在前。 | core/ClipboardStore.kt:68-69 | 无 | 无 |
| 剪贴板面板 | 点击粘贴 | `commitText(text,1)` 后回键盘，不经引擎。 | svc:2257-2260 | 无 | InputConnection |
| 剪贴板面板 | 清空 | 只清未置顶的。 | ClipboardStore.kt:108-110 | 无 | 无 |
| 剪贴板存储 | 入库规则 | 监听系统剪贴板变化，只取第 0 项并转成文本。Android 13+ 带 `IS_SENSITIVE` 标记的不入库。纯空白或超过 100000 字的丢弃。同文重复只刷新时间并保留置顶。未置顶的最多 50 条（`MAX_UNPINNED`），超出按时间淘汰最旧的，置顶项不受限。 | ClipboardStore.kt:28-32,71-94,112-117 | 无 | ClipboardManager |
| 剪贴板存储 | 持久化 | 文件 `filesDir/clipboard.json`，数组元素为 `{text,time,pinned}`。先写 `.tmp` 再改名。写盘在单线程 IO 上，读盘完成前不写，读完合并时内存里新复制的优先。设备本地，不同步。 | ClipboardStore.kt:34,138-170,42-44,130-136 | 无 | 文件、线程 |
| 剪贴板建议 | 候选条粘贴建议 | 服务存活期间有新复制内容、不是密码框直出、开关（`ui.android.clip_suggestion`，默认开）打开时，在条区显示建议。仅在没有候选行时显示。点击上屏，30 秒自动消失，有关闭按钮。**自己复制候选文本也会触发**（`copyCandidate` 写剪贴板后进历史并弹建议）。 | svc:226-229,1399-1402,2270；keyboard/BarView.kt:76,483-493 | 无 | ClipboardManager |
| 文本编辑面板 | 版面 | 4×3 网格外加底行「撤销」「重做」（各占半行）。第一行：全选、↑、剪切、行首。第二行：←、选择、→、行尾。第三行：复制、↓、粘贴、⌫。方向键和「选择」用字母键底色，其余用功能键底色。选择态下「选择」按钮加粗并变强调色。 | panels/TextEditingWindow.kt:352-400 | 无 | View |
| 文本编辑面板 | 选择与移动 | 选择模式记锚点，用 `getExtractedText` 加 `setSelection` 实现，不发带 Shift 的方向键。取不到 ExtractedText 的宿主退回 DPAD 键（只能移不能选）。左右移动跳过代理对。上下按「行内偏移」保持列。行首行尾按 `\n` 判断。全选、剪切、复制后退出选择态，粘贴不退出。 | svc:2141-2260（moveCaret 约 2185-2250） | 无 | InputConnection、ExtractedText |
| 文本编辑面板 | 剪切复制粘贴全选 | 用 `performContextMenuAction`，对应 `android.R.id.cut/copy/paste/selectAll`。 | svc:2147-2160 | 无 | InputConnection |
| 文本编辑面板 | 撤销重做 | 发 Ctrl+Z / Ctrl+Shift+Z 按键事件。 | svc:1895-1900 | 无 | KeyEvent |
| 文本编辑面板 | keymap 功能映射 | `select_all`、`cut`、`copy`、`paste`、`undo`、`redo`、`para_start`、`para_end` 复用同一套编辑动作。 | svc:1180-1198 | 无 | 无 |
| 会话 | 无痕/学习暂停 | 以下情形暂停学习：应用带 `IME_FLAG_NO_PERSONALIZED_LEARNING`，文本密码框（含可见/Web 密码），数字密码框。判定按每个输入框重算，先于 `focusGained` 下发。无痕时表情和符号的「最近」同时暂停，条区显示无痕标记。 | core/LearningPolicy.kt:236-249；svc:575-577,2021-2035 | `setLearningSuspended(on)` | EditorInfo |
| 会话 | 联想悬停 | 手指按在候选条、展开面板开着、弹出菜单或提示卡时，暂停联想自动隐藏（出厂 5 秒），松开后重新计时。三个原因（TOUCH、EXPANDED、POPUP）合并成一个布尔值，状态变化时才下发。收键盘时清空。 | svc:1286-1293,338；service/AssocHold.kt | `assocHold(bool)` | 无 |
| 会话 | 光标前文报告 | 每次光标变动后读 32 个字符（`PRECEDING_CHARS`）报给核心，读不到或密码框报空串。内联编码挂着时（`candidatesStart>=0`）不报。 | svc:670-683,383 | `setPrecedingText` | getTextBeforeCursor |
| 会话 | 同步触发 | 弹键盘时调用 `syncIfDue`：设置文件 `localRoot/sync/settings.toml` 不存在就完全跳过。后台线程、`kicking` 防重入，失败静默。设备名取 `Settings.Global.DEVICE_NAME`（可空）和厂商+型号。 | core/SyncHub.kt:181-221；svc:619 | `MobileSyncHandle(...)`、`syncIfDue(secs)`、`getSettings()` | Settings.Global、Build |

---

## 2. 会话层：职责与关键时序

**分层**
- `ImeSession`（`core/ImeSession.kt:179-303`）是接口，不含 Android 类型。
- `RustSession` 持有 `WindCore`，是真实现。
- `DeferredSession` 是异步外壳，持有真会话 `delegate`。
- `FakeSession` 是没有 `.so` 时的占位，鸿蒙端不需要。

**要点（鸿蒙端必须复刻的语义用「★」标出）**

1. ★ **核心必须异步构造**（`DeferredSession.start`，`core/DeferredSession.kt:113-142`）。后台线程 `wind-core-init` 依次做三件事：`prepareData()`（出厂数据拷出）、`RustSession.getOrCreate(...)`、post 回主线程设置各项状态并置 `delegate`。原因是构造含三层配置加载、打开 redb、编译词库，主线程做过会 ANR（注释记录实测）。
2. ★ **初始化完成前（`delegate==null`）和后台命令进行中（`busy`）按键怎么处理**（:165-179）。`keyPressed` 返回 false，由宿主默认处理（字母直接上屏），绝不吞键、不等锁，也不缓冲重放。同时往 `KeyDropStats` 记一笔 `CORE_BUSY_BYPASS`。其余带返回值的调用在忙时给空值：
   - `candidateSelected` 返回 false。
   - `candidateWindow` 返回空页。
   - 菜单、提示、读法、`separatorKey`、`keypadActive` 等返回空或 null。
   - `schemas()` 返回最近一次缓存（`lastSchemas`）。
3. ★ **不取返回值的调用在核心未就绪时被丢弃**，但下面几项会先记下，就绪后补设（:152-156,185-189,226-249）。`setLearningSuspended` 和 `setKeypad` 补设后立即生效。

   | 补设项 | 默认值 |
   |---|---|
   | `learningSuspended` | false |
   | `autoSpace` | true |
   | `touchQuickTrigger` | false |
   | `keypad` | false |
   | `candidateComments` | false |
   | `listener` | 就绪时一并补设 |

   这样首次弹键盘就落在无痕框里时，输入也不会被学进去。
4. ★ **忙时排队**（:73-104）。单线程 `wind-core-switch`，保证按提交顺序执行。可能现编词库的命令（`SelectSchema`、`English`、`ReloadConfig`、`SetShuangpinLayout`）一律入队。`TogglePunct/Width/S2t` 不入队，不忙时直接执行。其余不取返回值的调用（`focusGained`、`reset` 等）在忙时也入队保序。入队时 `pending++`，首次 0→1 回调 `onBusyChanged(true)`。完成后经主线程 post 减计数，归零回调 `onBusyChanged(false)`。UI 在 busy 超过 300ms 才显示「词库准备中」（`SWITCH_HINT_DELAY_MS`），结束后要重读方案并刷新快捷面板和键盘选择面板。
5. ★ **进程内核心单例**（`RustSession.getOrCreate`，`RustSession.kt:58-65`）。服务重建（切换输入法、配置变更）时复用同一个 `WindCore`，原因是两份核心会争抢 redb 文件锁，实测每键延迟 140~480ms。核心无状态，焦点和组合在 `focusGained` 时重置。
6. ★ **回调线程**。核心的泵线程在非主线程回调 `onCandidates/onHideCandidates/onStatus/onToast`，一律 `Handler(mainLooper).post` 回主线程再触发 `listener`（`RustSession.kt:142-145`）。`keyPressed/candidateSelected/setLeadingReading/reset` 返回的 `ops` 在**调用线程（主线程）同步**派发为 `UiEvent.Edits`（`deliver`，:338-357）。构造期泵线程可能已回调，所以用可空 `sessionRef` 规避竞态（:83）。
7. ★ **按键同步调用，且在主线程**：`core.press`（:257）。耗时超过 16ms（`FRAME_BUDGET_US = 16_000L`）记 warn 日志，候选拉取同样监控。候选正文不在 `Candidates` 帧里，要用 `candidateWindow(offset, limit)` 拉取，且不要一次拉太多（预取 24 条）。
8. ★ **崩溃保护 `CoreGuard`**（`core/CoreGuard.kt`）。所有 `core.*` 调用都经 `guard.run(what, fallback){...}`，只兜 `Exception`，`Error`（如 OOM）照抛。第一次出错时发 Toast「输入法核心出错，已恢复；反复出现请反馈」，之后只记日志。`press` 兜底返回 null，调用方视为「核心未处理，交给宿主上屏」。`schemeEngineType` 里未知方案（`ConfigException`）当作正常情况，不算出错。
9. **`CrashLog`**（`core/CrashLog.kt`）管 Kotlin 侧未捕获异常，在 `Application.onCreate` 最先装。栈写到 `noBackupFilesDir/crash/last_crash.txt`，只留最近一次，超过 16000 字截断并附「…（已截断）」。写完交还原处理器，记录本身出错不阻挡系统处理。格式为：时间 `yyyy-MM-dd HH:mm:ss Z`、线程名、栈。用于「分享诊断信息」。
10. **日志级别**（`core/LogLevel.kt`，`RustSession.kt:77-81`）。构造核心之前先决定级别，读 `userRoot/config.toml` 的 `debug.log_level`，再读 `dataDir/config.toml`，都没有就用 `warn`，认不出的值不采用。合法值：off/error/warn/info/debug/trace。级别只能在进程启动时设置一次，改设置要重启进程。`debug/trace` 时 K 侧才记带文字的逐键日志。出厂默认 `warn` 是为了避免用户文字进日志。
11. **诊断辅助**。`KeyDropStats`（环形缓冲 50 条，只记原因和时间，不记内容）有 6 种原因：`CANCEL_ACTION`、`DRIFT_CANCEL`、`POPUP_CANCEL`、`SECOND_FINGER_IGNORED`、`CORE_BUSY_BYPASS`、`NO_INPUT_CONNECTION`。`UiTrace`（环形缓冲 150 条）分类为 insets/commit/layout/rebuild/input，输入记录只含包名和 inputType、imeOptions 的十六进制，不含输入框文字。
12. ★ **`Application.onCreate` 的顺序**（`WindInputApp.kt:362-402`）：
    1. 装 `CrashLog`。
    2. 设置同步环境变量（仅调试包）。
    3. 调试包开 StrictMode。
    4. 注册诊断段「触摸丢键统计」。
    5. 构造 `DataDirs`。
    6. **同步**执行 `LegacyUserDataMigration.run`，然后 `MobileDirMigration.run`，然后 `ensureCreated`。迁移必须在核心构造和键盘读配置之前完成，且顺序不能反。
    7. 后台线程 `assets-install` 执行 `installIfNeeded`。
    8. 后台线程预载 `.so`。
13. **出厂数据安装**（`core/AssetsInstaller.kt`）。版本锚点是 `versionCode:lastUpdateTime`，存在 `data/.installed_version`。不一致就把 assets 的 `data/` 整树覆盖拷到 `filesDir/data`，用户层不动。每个文件先写 `.name.tmp` 再改名，防止并发读到截断文件。同版本重装也重放（注释写明原因：开发迭代时避免读到旧数据）。
14. **输入生命周期**（`svc:566-585,658-668`）。`onStartInput`：先判学习暂停并下发，再判密码框直出，然后 `session.focusGained()`，最后 `reportPrecedingText()`。`onFinishInputView` 清掉组合态，不清会在下次弹键盘时冒出旧编码。直出（密码框）时**不得调用** `keyPressed`，这个判断在宿主做，因为核心的 `latin_input()` 含密码框强制英文。

**按键结果的数据模型**：`EditOp` 是指令流，有 5 种。`kind` 判别位取值 0/1/2/3/4：Commit / SetComposition(text, caret) / DeleteBackward(count) / ReplaceBackward(count, text) / MoveCursor(delta)。遇到未知值要**报错**，不能静默忽略（`RustSession.kt:366-373`）。宿主应在一个批编辑里按序执行（对应 `beginBatchEdit`，`svc:1095`）。`ops` 里的 DeleteBackward 按码点计数，宿主要换算成自己的单位。

### 用到的 uniffi 方法清单（供鸿蒙绑定对照）
- **构造与日志**：`initLogging(level)`、`WindCore(dataDir, userRoot, localRoot, "pinyin", UiEventListener)`。
- **生命周期与状态**：`focusGained`、`focusLost`、`setLearningSuspended`、`assocHold`、`setPrecedingText`、`setAutoSpace`、`setTouchQuickTrigger`、`setKeypad`、`keypadActive`、`keypadSupported`、`schemaSettings(id).engineType`。
- **按键与选词**：`press(PressKey{Char(str,shifted)/Keypad(str)/Space/Backspace/Enter}, KeySource)`、`pressLiteral(text)`、`keyDown(0x1B,0)`（reset）、`selectCandidate(idx)`、`selectCandidatePlain(idx)`。
- **候选窗口**：`candidates(offset,limit)`、`candidatesWithComments(offset,limit)`（返回 items/offset/total/selected/comments/textSegments/rebuilt）、`leadingReadings`、`setLeadingReading(head, origLen)`、`candidateMenu`、`candidateTooltip`、`candidateMenuRun(idx, action)`。
- **方案与命令**：`schemas()`、`shuangpinLayouts()`、`separatorKey()`、`runCommand(EngineCommand{English, SelectSchema(idx), TogglePunct, ToggleWidth, ToggleS2t, ReloadConfig, SetShuangpinLayout(id)})`。
- **其他**：`phrases()`（keymap 的 phrase 功能）、`MobileSyncHandle`（同步）。
- **回调 `UiEventListener`**：`onCandidates(composing, hasCandidates, preedit, preeditCaret, modeLabel, selected, page, totalPages)`、`onHideCandidates`、`onStatus(chineseMode, iconLabel, latinInput, fullWidth, chinesePunct, s2tEnabled, s2tShown)`、`onToast(text)`。

---

## 3. 持久化清单

| 位置 | 内容 | 来源 |
|---|---|---|
| `filesDir/data/`（出厂层） | assets `data/` 整树，含 schemas、config.toml、symbol_pages.toml、layouts、skins、keymap_presets、icons、emoji、assoc、system.*.toml 等。`.installed_version` 是版本锚点。 | AssetsInstaller.kt:117-135；DataDirs.kt:27 |
| `Android/data/<包>/files/`（`userRoot`，用户层） | 核心的 `config.toml`、`schemas/`、`schema_overrides/`、用户词库、统计、`meta.toml`、`userdata.redb.state`，以及迁移标记 `.migrated_from_private`。 | DataDirs.kt:33；LegacyUserDataMigration.kt:255 |
| `userRoot/mobile/keyboard.toml` | 键盘配置，键均为 `ui.android.*`，点分键写成 TOML 节，值支持 Boolean/Long/Double/String（换行转义成 `\n`）。 | DataDirs.kt:59；UserConfig.kt |
| `userRoot/mobile/` 其他 | `keymap.toml`、`keymap_editor.toml`（叠加次序：预设 < editor < 手写 keymap.toml）、`skins/<id>/skin.toml`、`skin_prefs.toml`（`active="<id>"`）、`layouts/`、`icons/`、`symbol_pages.toml`（覆盖出厂符号数据）。 | DataDirs.kt:37-52,81-87 |
| `filesDir/rust/data/WindInput/`（`localRoot`） | 核心本地目录：词库编译缓存、日志，以及 `sync/` 下的同步设置、状态、机密（`sync/settings.toml`）。备份规则排除 `sync/`。 | DataDirs.kt:62；SyncHub.kt:178 |
| `cacheDir/dict` | wdat 编译缓存，可再生。 | DataDirs.kt:68 |
| `filesDir/clipboard.json` | 剪贴板历史，不进同步树。 | ClipboardStore.kt:34 |
| `noBackupFilesDir/crash/last_crash.txt` | 最近一次 Kotlin 崩溃栈。 | CrashLog.kt:309-315 |
| SharedPreferences `recent_emoji` | 键 `items`，值为 `\u0001` 分隔的字符串，容量 40。 | RecentStore.kt:138-158；svc:230 |
| SharedPreferences `recent_symbol` | 同上，符号。 | svc:231 |
| SharedPreferences `ime_state` | `t9_schemas`（StringSet，记着用九宫格的方案 id）、`last_chinese_schema`（切到英文前的中文方案 id，找不到则回 `pinyin`）。 | svc:364,406,908-914,1507-1515,1582 |
| SharedPreferences `ime_onboarding` | `first_pick_shown`，首次方案卡片弹过没有，只弹一次。 | svc:410,1620-1636 |
| SharedPreferences `ime_insets` | 竖/横屏底部避让缓存（键 `bottom_portrait` / `bottom_landscape`）。 | InputRootView.kt:225-233 |
| keyboard.toml 键（本范围相关） | `ui.android.toolbar_pins`、`ui.android.symbol_lock`、`ui.android.clip_suggestion`、`ui.android.hidden_schemas`、`ui.android.long_press_delay`、`ui.android.candidate_comment`、`ui.android.auto_space`、`ui.android.touch_quick_input`、`ui.android.one_hand_last`。 | svc 对应位置 |
| 不落盘 | 手动无痕、`selecting`（选择模式）、符号页内的标签选中。 | svc:2027-2032 |

---

## 4. 容易被移植漏掉的细节

1. **「最近符号」不在符号页里显示**，而是显示在条区候选行里。符号页打开且没在打字且有记录时才出现，点了上屏，没锁定就回键盘。「常用」tab 是固定 48 个符号，不混入最近。（`svc:2297-2319`，`SymbolWindow.kt:67-75`）
2. **符号、表情点击后，有编码要先上屏首选**：用 `candidateSelected(0, autoSpace=false)`，没有候选就发 Enter 上屏原文。`commitDirect` 这一步容易漏。（`svc:2286-2296`）
3. **「最近」只写不刷**：点符号后记录会更新，但网格不立即刷新（避免手指下格子移位）。下次进来才更新。（`SymbolWindow.kt:84`）
4. **无痕会同时暂停学习和两个「最近」记录**，因此键盘选择、快捷面板的无痕格还有「无痕·本框」强制态。（`svc:2030-2034`）
5. **英文方案不是「英文直输」**：英文方案有补全候选，是普通方案格；「英文直输」才是引擎英文命令，字母直出、无候选。选中态判据也不同（`chineseMode==false` 才高亮直输）。中英键判断英文要用 `latinInput`，不能用 `chineseMode` 或 `modeLabel`。（`KeyboardChoices.kt:86-107`，`svc:150-160`）
6. **开关选中态不自记，以引擎推送为准**。简繁格在 `s2tShown` 未到达前不显示，防止首次打开格数跳变。（`QuickPanelWindow.kt:99-105`）
7. **切方案后要补刷两个面板**：方案缓存在忙时是旧的，`onBusyChanged(false)` 时必须刷新快捷面板（临时拼音格）和键盘选择面板。（`svc:208-216`）
8. **「词库准备中」提示有 300ms 延迟，且在收键盘时不撤销**，避免再弹键盘时提示已没了而词库还没好。（`svc:196-206,718`）
9. **展开候选的 `rebuilt` 语义**：核心扩容重建候选池后前段顺序可能变，必须整份重取并原地替换，不能只在尾部追加，否则按下标选词会选到别的词。（`svc:1437-1466`）
10. **候选注释、分段要和候选保持下标对齐**：注释比候选短（开关中途切换）时要按下标补空串。（`svc:1450-1455`，`ExpandedCandidatesWindow.kt:232-241`）
11. **选中即返回**：展开面板选词后立即回键盘，候选清空时若停在展开面板也要自动回键盘。展开状态下要开联想悬停，退出时关闭。（`svc:338,1070-1074,2103-2136`）
12. **剪贴板读盘前不写盘**，合并时内存里新复制的内容优先；写盘用先 `.tmp` 再改名；监听只在服务存活期间有效，服务不在时的复制会漏掉。（`ClipboardStore.kt:42-44,130-156`）
13. **剪贴板建议的触发条件较多**：不是密码框、开关开着、当前没有候选行；30 秒消失；自己复制候选也会触发。（`svc:226-229`，`BarView.kt:483-493`）
14. **面板打开时条区要隐藏，保留条区的例外要显式声明**：展开候选和符号页的返回入口在条区上，一并隐藏会无路可退。面板自带的高度必须等于条区加键盘，否则窗口高度会跳。（`InputWindow.kt:8-25`，`svc:326-339`）
15. **工具栏最多 5 个**，且默认值只是缺省：老用户已保存的配置不覆盖。预览项拖动要抬手才保存，不能边拖边写盘，否则重建视图会给正在分发的触摸发 CANCEL。（`ToolbarItem.kt:39-55`，`QuickPanelWindow.kt:423-431`）
16. **首次方案卡片**：第一次在普通文本框弹键盘时弹一次，真弹出来才记下标志，密码框和网址框不算。标志存独立的 prefs，因为 `ime_state` 会被测试脚本整份重置。核心没起来时不弹，就绪回调里再试。（`svc:1608-1636`）
17. **用户层目录不可回退到私有目录**：外部存储取不到就直接报错。鸿蒙端要想清楚用户可编辑目录放哪，并保证与同步目录一致。（`DataDirs.kt:17-19,33-34`）
18. **目录迁移的顺序和规则**：先 `LegacyUserDataMigration`（`filesDir/user` 搬到 `userRoot/keyboard`，旧核心配置搬到根），再 `MobileDirMigration`（`keyboard/` 搬到 `mobile/`，`config.toml` 改名 `keyboard.toml`）。目标已有的不覆盖，全部复制成功才删旧。鸿蒙端若是全新安装可不做迁移，但要保留 `mobile/` 命名和 `keyboard.toml` 不与 PC 的 `config.toml` 同名的约定，同步时按目录区分归属。
19. **UserConfig 的缓存失效**：按 `修改时间+大小` 缓存解析结果，本进程写入直接换表（秒级时间戳下同一秒同长度的两次写分不出来）。外部（设置页、脚本）改文件靠这两个值发现。另外，`UserConfig` 是过渡实现，正式配置由核心负责。（`UserConfig.kt:14-82`）
20. **候选长按菜单项**：动作名为 `move_top/move_up/move_down/delete/reset/toggle_common/copy`，文案由核心给。`copy` 不经核心，由宿主自己写剪贴板。（`ImeSession.kt:305-308,260`）
21. **键盘面向核心的只读判断要现问**：分词键 `separatorKey()` 随方案和设置变化，开始打字时现问一次；九宫格是否生效 `keypadActive()` 同理。（`svc:1050-1052`）
22. **`commitText` 与组合区**：`SetComposition` 为空或占位组合（桌面 TSF 为定位候选窗挂的空格）要当成「清空内联编码」，不能写进输入框；内联编码默认关（`ui.android.inline_preedit`）。（`svc:1100-1120`）

### 待确认
- `SymbolPages` 的用户层覆盖路径在注释里写 `filesDir/user/...`，代码走 `mobileDir`，我按代码为准，但没有实机验证过覆盖是否生效。
- `symbol_pages.toml` 中符号的总数没有逐类统计，只数了分类名。
- `QuickPanelWindow` 的格子里「单手」「设置」等格子对应的 `ToolbarItem` 都与核心无关，未逐一追到 `applyOneHand` 的实现，属其他范围。
- `PanelIcon` 的矢量图标集在 `keyboard/` 下，不在我负责的范围，移植时需要另行对照。
