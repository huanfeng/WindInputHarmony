# 输入法中枢移植状态（安卓 WindInputImeService → 鸿蒙 ImeController）

对应安卓：`service/WindInputImeService.kt`、`core/ImeSession.kt`、`keyboard/InputRootView.kt`。
鸿蒙落点：`inputmethod/ImeController.ets`（中枢）、`inputmethod/EditorBridge.ets`（InputConnection 对照）、
`inputmethod/InputRootModel.ets`（根布局状态，取代 KeyboardState.ets）、`inputmethod/HubListeners.ets`
（各视图 Listener 的适配类）、`inputmethod/PlatformIo.ets`（文件 / 偏好 / TOML 的平台实现）、
`pages/Keyboard.ets`（根布局视图）、`service/EditorText.ets`（纯逻辑，host 测试覆盖）。

## 方法对照

| 安卓 | 鸿蒙 | 说明 / 差异 |
|---|---|---|
| onCreate | onCreate + createCore + onCoreReady | 核心经 DeferredSession 后台建；数据目录 core/DataDirs |
| onDestroy | onDestroy | |
| onCreateInputView | setupRoot + createPanel + pages/Keyboard | Panel.setUiContent 加载页面；Model 经 AppStorage 共享 |
| onEvaluateFullscreenMode / onEvaluateInputViewShown | — | 鸿蒙无全屏抽取模式，不需要 |
| onShowInputRequested / refreshHardKeyboardOnly | 未做 | 没有「接了物理键盘」的查询接口；applyHardKeyboardOnly 已留 |
| onKeyDown / onKeyUp / hardKeyToEngine | onHardKeyEvent / hardKeyToEngine | KeyboardDelegate 'keyEvent'；事件不带字符（unicodeChar=0，uitest 注入实测）时用 HardwareKeys.usLayoutChar 按美式布局从键码推 |
| applyKeyboardDimens / effectiveGeometry / configuredRowHeightDp / barDims | 同名 | |
| （窗口尺寸） | checkPanelSize / querySystemInset | adjustPanelRect(FLG_FIXED, EnhancedPanelRect)，顶部余量不在 inputRegion；横竖屏分别算、按 70% 上限夹 |
| onStartInput / onStartInputView | onStartInput(inputStart) / onStartInputView(keyboardShow) + applyEditorAttribute | |
| onUpdateSelection | onUpdateSelection（selectionChange） | 无 candidatesStart/End；用「自己 400ms 内改过」区分外部移动 |
| onViewClicked | onShowCb（键盘已显示又来 keyboardShow）+ onUpdateSelection + onTextChange | 鸿蒙无点击回调：点已聚焦的框实测只来 editorAttribute + keyboardShow，这时有编码就作废；宿主改文本（textChange 非自己所致）同样作废 |
| onUpdateEditorToolType | — | 无对应 |
| reportPrecedingText / updateAutoCaps / noAutoCapField | 同名 + service/EditorText.capsAtCursor | TextUtils.getCapsMode 移植为纯函数；大写方式取 EditorAttribute.capitalizeMode（宿主 autoCapitalizationMode，API 20） |
| onFinishInputView / onFinishInput / abandonComposition / clearInlineComposition | 同名 | 内联组合用 setPreviewText，宿主不支持时退回条区预编辑 |
| isPasswordField / enterActionLabel / enterPerformsAction | isPasswordPattern 等辅助函数 | 按 TextInputType / EnterKeyType。ArkUI 密码框（InputType.Password）由系统安全键盘接管，第三方输入法收不到 inputStart（实测），直输分支只对拿得到的密码类 pattern 生效 |
| applyEditorScene / refreshSchemaKeys / settleBeforeSwitch | 同名 | |
| t9* / schemeType / syncT9 / refreshT9 / onSideReading | 同名 | schemeType 经 core.schemaSettings(id).engineType |
| keyboardEntries / hiddenSchemas / currentEntryIndex | 同名 | |
| onUiEvent / applyEdits | onUiEvent / onCandidateFrame / onStatus / deliverResult / applyEdits | |
| isCompositionPlaceholder / moveCursor | service/EditorText + EditorBridge.moveCursor | moveCursor 用方向键相对移动：紧跟上屏读到的光标还是上屏前的，按绝对位置设会落空（自动配对后光标没进引号间） |
| showToast | showToast → 页面 promptAction | 面板页未加载时只写日志 |
| engineKey / onKeyFunc / onKeyPhrase / onKeyAction / performKeyAction | 同名 | |
| onBarTouch / holdWhileShowing / 候选长按菜单 / copyCandidate | 同名 | 复制走 pasteboard |
| oneHand* / applyOneHand / setOneHand / applyGaps | 同名 + switchOneHandSide | |
| onCandidateSelected / onNeedMoreCandidates / toggleLanguage | 同名 | |
| syncSubtypes / applySystemSchema / onCurrentInputMethodSubtypeChanged | syncSubtype / onSubtypeSelected（只在电脑形态同步） | 鸿蒙子类型是静态声明的，只列内置方案；切方案的命令在队里时不同步（方案列表是旧缓存，回调会成误选），忙完再同步 |
| onKeyLongPress / 首启方案选择 / showSchemaPicker / selectSchemaFromKey / longPress* | 同名 | |
| onCursorMove / 退格手势（Select / SwipeDelete / Restore / ClearAll…） | 同名 + PanelBackspace | 扩选删 / 删光标前 / 清空的恢复点按删前选区推算（EditorText.anchorAfterDelete）：删完立刻读的光标是删前的 |
| selectionOf | EditorBridge.selection() | 无 getSelectedText：先记下选中文字再建选区 |
| sendUndoRedo | 只弹提示 | 鸿蒙不能向宿主发 Ctrl+Z；ExtendAction 公开值只有 0/3/4/5，实测硬发 1、2 宿主无反应 |
| 工具栏 / 快捷面板 / 键盘选择 / 固定项 | 同名 | |
| openSettings / onOpenSettings / onSideCustomize | 同名 | startAbility 带 settings_page 等参数；EntryAbility 尚未解析这些参数 |
| onSwitchInputMethod | 键盘里自绘卡片：getInputMethods(true) 列已启用的输入法，switchInputMethod 直接切；末项去系统的输入法页 | 安卓弹系统选择框；鸿蒙的 showOptionalInputMethods 已废弃 |
| onVoiceInput / findVoiceInput / voiceInputAvailable | voiceInputAvailable=false | 无语音输入法子类型可切 |
| incognito / applyLearningSuspended | 同名 | |
| onToggleExpanded / onPasteSuggestion / refreshReadings / 展开候选 | 同名 | |
| 文本编辑（onEditAction / moveCaret / lineStart / lineEnd） | onEditAction / moveCaret / moveCaretByKeys | 行首/尾用方向键 HOME/END；全选/剪切/复制/粘贴走 sendExtendAction |
| 剪贴板监听 | startClipboardWatch / readSystemClip → ClipboardStore.offerClip | pasteboard 'update' |
| 表情 / 符号面板回调 | 同名 + setBarFrame / showT9Symbols | 最近使用经 preferences（putSync + flushSync，force-stop 不丢） |
| commitDirect | 同名 | |

## InputConnection 对照

见 `inputmethod/EditorBridge.ets` 文件头。做不到的：beginBatchEdit/endBatchEdit（逐条执行）、
getSelectedText、发 Ctrl+Z/Ctrl+Shift+Z。

## 模拟器验证（pages/dev/InputDev 宿主页）

- 拼音 ni → 条区出候选 → 空格 / 点选上屏；退格删字；中英切换（提示「清风英文」）；英文 hi + 空格；
  Shift 后 a → A；回车；123 数字键盘；五笔 ab + 空格 → 「节」「节奏」。
- 顶部透明余量：宿主按钮落在余量高度内，点击到达宿主（probe=click）。
- 快捷面板 / 表情 / 剪贴板 / 文本编辑面板能打开；文本编辑：← + 退格删中间字、全选 + 剪切清空。
- 粘贴（sendExtendAction PASTE）在 number 输入框未生效，待在普通输入框复测。

## 未完成

- 物理键盘专用模式检测、导入方案的子类型、语音输入、撤销/重做（平台限制）、密码框（系统安全键盘接管，平台限制）。
- mobile/icons 用户图标覆盖未接（面板用内置图标）。
- getSystemPanelCurrentInsets 是 API 21，compatibleSdkVersion 15 的设备上会走异常分支（底部不补系统条）。
- 横屏、单手、长按菜单、候选长按卡片、皮肤切换尚未在模拟器上逐项点验。
