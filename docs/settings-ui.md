# 设置 App 界面框架（settings/ui/）

对应安卓 `settings/SettingsActivity.kt`（导航、首页、清单驱动的分组页、各类行）与 `SettingsChrome.kt` / `TextRow.kt`。
设置页**不持核心**：一切读写经 `ipc/RpcClient`（见 [ipc.md](ipc.md)）。

## 文件

| 文件 | 内容 | 安卓 |
|---|---|---|
| `pages/Index.ets` | 设置首页：`Navigation` 根（首页内容）+ `navDestination` 分派；页面可见时连输入法进程、离开时放开；接收直达请求 | SettingsActivity / SettingsApp |
| `settings/ui/SettingsSession.ets` | 单例会话：RpcClient、清单、`RpcTextFile(mobile/keyboard.toml)`+`UserConfig`、`RpcConfigBackend`+`SettingsValues`、导航栈、提示口；`@Observed SettingsState`（`version` 等） | SettingsApp 顶层状态、CoreAccess |
| `settings/ui/SettingsNav.ets` | `Route`、压栈 / 返回 / 直达；**代码区块注册点**（`SlotKey`、`registerSlot`、`registerSubPrefix`） | Route、PageScreen / SubScreen 的 when |
| `settings/ui/SettingsSlotTable.ets` | **登记表**：哪个位置画什么，含给后续任务的占位 | 同上 |
| `settings/ui/SettingsScreen.ets` | 一屏（`NavDestination`）：标题栏（返回、标题、「恢复默认」）+ 滚动内容，按路由分派 | Screen |
| `settings/ui/ManifestScreens.ets` | 清单驱动：一级页 `PageScreen`、二级页 `SubScreen`、`MoreScreen`、`pageReset`、`SlotList`、`ImeStatusNote` | PageScreen / SubScreen / MoreScreen / PageResetInTitle |
| `settings/ui/ItemRows.ets` | `ItemRow`（按类型）、`IntRow`（滑块，snapToStep，松手才写，预览）、`SelectRow`（下拉菜单）、`TextRow`（保存 / 还原）、`ItemsCard`、`ToggleGridCard` | ItemRow / IntRow / SelectRow / TextRow / ToggleGridCard |
| `settings/ui/SettingsChrome.ets` | `SmallTitle`、`SCard`、`TitleBar`、`NavRow`、`ToggleLine`、`TitleSummary`（标题 + ⓘ + 说明）、`InfoButton`、`NoteCard`、`GridChip`、对话框 / 提示 | SettingsChrome、NavRow、ToggleLine、WithTitleInfo |
| `settings/ui/SettingsSymbols.ets` | 图标（系统 HM Symbol） | SettingsIcons |
| `settings/ui/HomeScreen.ets` | 首页：开始使用（启用 / 切换 / 试一试）+ 分段 | HomeScreen |
| `settings/ui/AboutScreens.ets` | 关于、应用市场入口、诊断信息、开源许可、隐私政策 | AboutSection、DiagnosticsDialog、LicensesSection、PrivacySection、WindInputLogo |
| `settings/ui/ExtraSections.ets` | 恢复默认三档、联想学习、长按候选提示、Emoji 附加模块、键位文件状态、占位 | ResetSection、AssocLearningSection、TooltipSectionsSection、EmojiModulesSection、KeymapStatusNote |
| `settings/ui/TestPadView.ets` + `pages/TestPad.ets` | 「试一试」测试台 | TestPadActivity |
| `settings/SettingsScreens.ets`（纯逻辑） | 首页摘要、二级入口摘要、可见分组、更新状态句、恢复默认文案… | 同上各处的文案 |

## 路由

首页是 `Navigation` 根；每一层（一级页 → 二级页 sub → 详情 detail）是 `NavPathStack` 上的一个
`NavDestination`，参数是 `Route(page, sub, detail, title)`。返回 = 出栈（系统返回手势与标题栏箭头同效）。
安卓的 `via`（从方案「高级」进的方案设置页返回到「高级」）在栈里自然成立。

- 压栈：`SettingsNav.openPage(id, title)` / `openSub(route, sub, title?)` / `openDetail(route, detail, title?)`；
  方案设置页的标题是方案名：`openSub(route, schemeSub(id), name)`。
- 分派顺序（`SettingsScreen.ets` 的 `ScreenBody`，同安卓）：整页代码画 → 一级页 → 前缀子页 → 登记的详情页 →
  「更多设置」→ 登记的二级页 → 清单分组页。
- 直达：输入法 `openSettings` 带 `settings_page / settings_sub / settings_detail`，`EntryAbility` 转成
  `requestDeepLink`（AppStorage），首页清栈后把各层依次压上。调试：
  `aa start -a EntryAbility -b com.windinput.ime --ps settings_page keyboard --ps settings_sub 数字键盘符号`。
- 大屏分栏（`SettingsLayout.ets`，与安卓同规则）：平板 / 2in1 且窗口宽 ≥ 600vp 时 `Navigation` 切 `Split`，左栏首页
  （`settingsSelectedPage` 高亮），右栏是栈。分栏时 `openPage` 清栈压一页（先问 `SettingsNav.topGuard`），栈空自动压
  默认页（`Route.auto`），没动过就变窄则清栈回首页；右栏根页无返回箭头，系统返回退到后台（PC 上是最小化窗口）。
  分栏时首页「开始使用」三行收成一行，点进右栏的开始使用页（`START_PAGE`，`HomeScreen.ets` 的 `StartScreen`）：
  启用 / 切换两行 + 嵌入的测试台（`TestPadView` 的 `embedded`，定高、不抢焦点）。
- 「启用 / 切换输入法」都跳系统设置的输入法页（`imeSettingsUri`）：手机、平板是「系统 › 输入法」（uri `set_input`，
  启用列表与默认输入法都在这一页），鸿蒙 PC 是「键盘」页（uri `pc_keyboard`）。`input_method_settings` 只落到
  空白页；`getSystemInputMethodConfigAbility` 报的是系统自带输入法自己的设置页；`showOptionalInputMethods`
  已废弃，弹的是调试样式的选择框（均为模拟器实测）。

## 代码区块的注册方式（后续分区任务按这个挂）

清单之外的区块都是一个全局 `@Builder`，参数固定为 `SlotArgs`（`a.route` 是所在页的路由），用 `wrapBuilder`
登记到一个位置；框架在对应位置按登记顺序画。位置（`SlotKey`）：

| 位置 | 画在哪 | 现有登记 |
|---|---|---|
| `SlotKey.pageTop(page)` | 一级页、清单分组**之前** | schema（方案列表，占位）、stats（占位）、dict（占位）、about（关于） |
| `SlotKey.pageBottom(page)` | 一级页、清单分组**之后** | schema（「高级」入口）、ui（皮肤与几何占位、长按候选提示）、keyboard（两个入口，占位）、advanced（恢复默认） |
| `SlotKey.wholePage(page)` | 整页及其全部子路由都交给它 | sync（`SyncScreens.ets`；子页在 `SyncFlowScreens.ets`、`SyncClipCards.ets`、`TransferScreens.ets`） |
| `SlotKey.pageBar(page)` | 该页各层底部固定的按钮栏，在滚动区之下 | sync（子页的「上一步 / 下一步」等；主页面不占位） |
| `SlotKey.sectionBottom(page, section)` | 清单二级页的卡片之后、「更多设置」之前 | input/联想输入、input/快捷输入（入口占位）、input/Emoji/OpenCC、keyboard/键位 |
| `SlotKey.subpage(page, sub)` | 代码画的二级页（名字须在 `RESERVED_SUBPAGES`） | dict 四页、keyboard/数字键盘符号、keyboard/自定义键位、about/隐私政策、about/检查更新、schema/高级（均为占位或本批实现） |
| `registerSubPrefix(page, prefix, b)` | sub 以 prefix 开头的二级页及其详情层 | schema/`scheme:`（方案设置页，占位） |
| `SlotKey.detail(page, detail)` | 代码画的详情页 | input/快捷候选来源（占位） |

接一个分区：

1. 在 `settings/ui/` 下写你的 `@Component`（读写经 `SettingsSession.get()`：`callCore`、`rpc`、`values`、
   `userConfig`、`toast`、`bump()`；要随设置值重绘就 `@Consume('settings') st: SettingsState` 并在表达式里读
   `st.version`；要标题栏「恢复默认」就 `@Consume('screenChrome') chrome: ScreenChrome` 并在 `aboutToAppear` 设
   `chrome.reset`）。
2. 写一个全局 `@Builder function xxx(a: SlotArgs) { YourSection({ route: a.route }) }`。
3. 在 `SettingsSlotTable.ets` 把对应「占位」那行的 `wrapBuilder(pendingXxx)` 换成 `wrapBuilder(xxx)`。
4. 进下一层用 `SettingsNav.openSub / openDetail`；方案设置页里的分组是同一前缀登记下的 `route.detail`。

方案表单页复用行控件：`ItemRow({ item, values: <SchemeFormValues>, writer: <ItemWriter 实现>, ver, enabledRow })`，
`ItemWriter` 见 `SettingsSession.ets`（全局设置页由 `SettingsSession` 自己实现）。

## 读写与重绘

- 进入 / 回到设置页：`ensureImeProcess(true)`（attach 失败重试一次）→ `RpcConfigBackend.refresh()` +
  `RpcTextFile.load()` → `SettingsValues.load()` → `st.loaded = true`。没连上时页面显示 `ImeStatusNote`：
  准备中「正在连接输入法…」/ 不是当前输入法 / 「清风输入法未运行，请先弹出一次清风键盘，再回到这里。」。
- 写：`SettingsSession.write(item, v)` → `SettingsValues.set`（乐观改本地，后台按序提交 configSet + ReloadConfig
  或 keyboard.toml 带 ifMtime 写回）→ `st.version++`；提交失败经 toast 报出并重拉。
- 键盘项在输入法进程下次弹键盘时重读（同安卓）；引擎项即时生效。
