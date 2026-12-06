# 其余分组（被 emu-test.sh source；依赖 check / section / skip_section / reset_pad / tap_key / key_event 等）。
# 能在鸿蒙上直接移植的写成用例；做不到的写成 skip_section 占位并写清原因（同步到 docs/parity.md）。

section "[44] 物理键盘：按键进引擎、快捷键放行、只露条区"
# 只覆盖前两项（uitest keyEvent 走物理键盘那条路，InputMethodExtensionAbility 的 onKeyEvent）；
# 「只用物理键盘不弹软键盘」要改系统设置（安卓 show_ime_with_hard_keyboard），鸿蒙模拟器没有对应开关，没测
reset_pad
key_event $PHY_A; key_event $PHY_A; key_event $PHY_SPACE
check "物理键 aa + 空格" "式" "$(wait_pad_match '^式$')"
# Shift+字母在中文方案下进临时英文（安卓 v0.5.3 起 input.temp_english.shift_behavior 默认 temp_english，
# 物理键与软键同一条路），空格上屏；安卓脚本这条断言写于此前（直出大写），已过时
key_event $PHY_SHIFT_L $PHY_B; key_event $PHY_SPACE
check "Shift+字母：中文方案下进临时英文，空格上屏大写" "式B" "$(wait_pad_match '^式B$')"
reset_pad

section "[94] 组码中上滑 / 123 层打 -：首选上屏再接 -，不进编码、不翻页"
reset_pad
tap_keys a a
swipe_sym c
check "五笔 aa 上滑 -：首选上屏再接 -" "式-" "$(get_pad_text)"
reset_pad
tap_keys a a
full123; tap_cell 1 "${SYM_W[1]}" 0
check "五笔 aa 点 123 层 -：同上" "式-" "$(get_pad_text)"
leave123
reset_pad
swipe_sym c
check "空闲时上滑 - 照常出 -" "-" "$(get_pad_text)"
reset_pad

skip_section "[35] 简入繁出：开启后「我们」上屏为「我們」" "需要写核心配置 [input.s2t]；核心数据在输入法进程沙箱里，hdc shell 读写不了，宿主页写 files/user 的配置输入法进程也读不到（实测）"
skip_section "[36] 候选长按：提示卡 →「更多操作」→ 置顶第三个候选，再恢复默认" "未移植：提示卡 / 更多操作菜单是 Canvas 自绘，格子坐标未标定"
skip_section "[38] 设置页层级：首页 → 方案 → 五笔 → 上屏 → 返回；词库 → 我的词条、词库统计；联想学习数据" "未移植：设置页 e2e（ArkUI 原生控件，可用 dumpLayout 按文字找，待做）"
skip_section "[39] 长按中英键竖排菜单：上滑选全拼打 ni，再选回五笔；不滑就松手什么都不做" "未移植：竖排菜单格子坐标未标定（drag 手势可用）"
skip_section "[40] 开着「编码也显示在输入框里」：上屏后输入框不留占位符" "需要写 keyboard.toml 的 inline_preedit，同 [35] 写不进输入法沙箱"
skip_section "[41] 首次使用：第一次弹键盘先出方案卡片，选完不再出" "需要清「已弹过」偏好，输入法沙箱读写不了"
skip_section "[42] 无障碍：键与候选是读屏看得见、可按的虚拟节点" "鸿蒙键盘 / 候选是 Canvas 自绘，dumpLayout 里只有容器、看不到键与候选节点：安卓的虚拟节点（AccessibilityDelegate）尚未移植"
skip_section "[43] 单手模式：快捷面板开、收窄后照常打字、换边、退出" "未移植：安卓按无障碍节点点键；鸿蒙单手条的「换边 / 退出单手」是 ArkUI 文字，可用 dumpLayout 找，键盘收窄后的键位需另算"
skip_section "[46] 命令短语：打开出厂关闭的时间戳 tmts，打出来，再恢复默认" "需设置页操作命令短语开关，设置页 e2e 未移植"
skip_section "[47] 拼音首单元读法：xian 展开后左栏点 xi，候选换成 xi'an 的（西安）" "未移植：需切到全拼方案 + 展开候选面板坐标"
skip_section "[47] 横屏：键盘铺满整宽（挖孔在侧边）、输入框不被挤出屏外、照常打字" "未移植：模拟器旋转需 DevEco 侧操作，hdc 无 wm size / 旋转命令"
skip_section "[49] 智能联想：前缀词只显示补出的一截、出下一词；可开「空格选首个联想」" "需写配置（联想开关），同 [35]"
skip_section "[50] 联想看光标前文：逐字上屏「今」「天」，下一词按「今天」接" "需写配置，同 [35]"
skip_section "[51] 英文标签改成 A：中英键、英文补空格、联想态回车照常（判据是引擎的 latin_input，不是标签文字）" "需写核心配置 [ui.labels]，同 [35]"
skip_section "[52] 按键语义归核心：关自动空格、挪光标后句点、物理键数字选词、联想态上滑数字" "需写核心配置，同 [35]"
skip_section "[53] 英文组码时点符号页符号、九宫格数字：选词后不多补空格（commitDirect 不补）" "未移植：依赖英文方案 + 符号页 / 九宫格组合，待补"
skip_section "[53b] 文件关联的 intent-filter 匹配：.wpkg / zip 的 VIEW 与 SEND 都能解析到导入 Activity" "鸿蒙文件关联走 module.json5 skills.uris，无 aapt 对应的离线解析；方案导入未移植"
skip_section "[54] 导入方案：98 五笔（文件关联入口）预览 → 导入 → 可启用 → 删除" "方案导入 e2e 未移植（设置页 + 文件关联）"
skip_section "[55] 导入方案：覆盖自带方案要二次确认、列表与显示名随之更新，「恢复自带版本」回到自带名" "同 [54]"
skip_section "[56] 导入方案：覆盖被自带混输引用的自带方案（pinyin）并遮住自带词库，可恢复" "同 [54]"
skip_section "[57] 导入方案：非方案包 zip 如实报失败" "同 [54]"
skip_section "[58] 方案设置页：方案列表每行有齿轮，分组按方案类型列出，返回回到列表" "设置页 e2e 未移植"
skip_section "[59] 方案设置页：五笔改成英文标点，切走再切回后逗号出半角；选回「跟随全局」后恢复" "设置页 e2e 未移植"
skip_section "[60] 方案设置页：五笔改「全码唯一自动上屏」，打 wynb 立即生效；拨回默认后恢复" "设置页 e2e 未移植"
skip_section "[61] 方案设置页：标题栏恢复默认——分组页只清本组，第一屏清整个方案，扩展词库开关不受影响" "设置页 e2e 未移植"
skip_section "[62] 编辑工具栏：预览按顺序显示、拖动换位（往后、往前）" "未移植：编辑工具栏页（快捷面板「编辑工具栏」）坐标未标定"
skip_section "[63] 编辑工具栏：⊖ 移除、＋ 加入（排到末尾）" "同 [62]"
skip_section "[64] 编辑工具栏：满 5 个拒绝再加；完成后工具栏照新顺序摆" "同 [62]"
skip_section "[65] 数字键盘符号：设置页删除、拖动排序，键盘左列跟着变" "设置页 e2e 未移植"
skip_section "[66] 数字键盘符号：添加（重复拒绝、排到末尾）；恢复默认弹框确认" "设置页 e2e 未移植"
skip_section "[67] 键盘左列：惯性滑到底露出「自定义」，点开直达设置页" "设置页 e2e 未移植"
skip_section "[76] 关于：隐私政策页可打开，写明不联网与数据删除方式" "设置页 e2e 未移植"
skip_section "[77] 关于：分享诊断信息弹出系统分享面板" "设置页 e2e 未移植"
skip_section "[78] 高级：恢复键盘设置清掉 ui.android.*（弹框确认），词库与输入设置不动" "设置页 e2e 未移植"
skip_section "[79] 系统输入法子类型：标签是方案名，当前子类型随方案切换" "鸿蒙子类型只能在 input_method_config.json 里静态声明，不能按方案动态注册（见 hub-port-status），平台不适用"
skip_section "[80] 快捷输入：已有重复上屏候选时，上滑数字进缓冲，算式空格上屏结果" "未移植：快捷输入组（[80]–[91]）依赖重复候选与快捷来源配置，待补"
skip_section "[81] 快捷输入：从工具栏进入，已有重复候选时上滑数字同样进缓冲" "同 [80]"
skip_section "[82] 普通五笔组码时上滑数字：首选上屏再接数字（不选词）" "未移植（同 [45] 已覆盖上滑数字的主路径）"
skip_section "[83] 快捷输入：九宫数字页打 12+3 进缓冲（不顶重复候选上屏），空格上屏 15" "同 [80]"
skip_section "[84] 快捷输入：全键盘 123 层打 12-3.5（半角句点是原样上屏键）进缓冲，空格上屏 8.5" "同 [80]"
skip_section "[85] 无编码时九宫数字、句点、左列符号照旧原样上屏（中文模式句点不变「。」）" "同 [80]"
skip_section "[86] 五笔组码时九宫数字：首选上屏再接数字（不选词）" "同 [80]"
skip_section "[87] 设置「输入 → 快捷输入 → 小数保留位数」拖到 2：快捷输入里 1/3 上屏 0.33" "设置页 e2e 未移植"
skip_section "[88] 快捷候选来源：把「英文」拖到「拼音」之前，快捷输入 man 空格上屏英文" "设置页 e2e 未移植"
skip_section "[89] 快捷候选来源：关掉「英文」后快捷输入里不再出英文候选" "设置页 e2e 未移植"
skip_section "[90] 快捷候选来源：恢复默认（弹框确认）回到出厂来源与顺序" "设置页 e2e 未移植"
skip_section "[91] 快捷候选来源：打开「快捷输入历史」才出现「历史条数上限」" "设置页 e2e 未移植"
skip_section "[92] 联想：手指按在候选条上滑动超过 5 秒不收，松手后重新计时再收" "uitest swipe 速度下限 200px/s，一次滑动撑不满 5 秒；做不出长时间按住不放"
skip_section "[93] 联想：长按候选弹出提示卡，卡开着超过 5 秒联想不收；收起卡片后重新计时再收" "未移植：提示卡坐标未标定"
skip_section "[95] 键位覆盖：z 上滑《、c 下滑——、x 下滑全选" "需往 mobile/keymap.toml 推文件，输入法沙箱写不进"
skip_section "[96] 键位覆盖：z 上滑模板 {date}" "同 [95]"
skip_section "[97] 有编码时空格上滑选第二候选、中英键上滑选第三候选" "需写 keyboard.toml（second_candidate_swipe 等），同 [35]"

