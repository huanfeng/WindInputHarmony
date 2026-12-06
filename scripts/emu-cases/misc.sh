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

skip_section "[41] 首次使用：第一次弹键盘先出方案卡片，选完不再出" "做不出：已弹过的标记存在输入法进程的 ime_onboarding 偏好（preferences，不是文件）里，hdc shell 进不了沙箱、RPC 的文件根（user / mobile / local / data / tmp）也够不到偏好目录；清它要给输入法进程加一条 RPC，属产品代码"
skip_section "[42] 无障碍：键与候选是读屏看得见、可按的虚拟节点" "暂保持：另一任务正在给键盘与候选栏加虚拟节点（dumpLayout 里键、候选已是 Text 节点，读屏名与可操作性待该任务验收后再写断言，同安卓 uiautomator --windows 的那组节点）"
skip_section "[79] 系统输入法子类型：标签是方案名，当前子类型随方案切换" "鸿蒙子类型只能在 input_method_config.json 里静态声明，不能按方案动态注册（见 hub-port-status），平台不适用"

