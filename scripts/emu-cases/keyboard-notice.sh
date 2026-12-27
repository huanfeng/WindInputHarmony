# 键盘内提示：键盘开着时提示写在条区顶上的一行里，不弹 Toast（被 emu-test.sh source）。
# 排队规则（停多久、打字时等不等、合并）由 tests/host/keyboard/NoticeQueue.test.ts 守，这里只守接线：
# 提示确实出现在面板里、过时自己消失、不改面板高度。

section "[99] 键盘内提示：编辑面板点撤销，提示写在面板顶上一行，约 4 秒后消失"
reset_pad
tb_tap 4
top0="$(panel_top)"
tap_xy $(( W / 4 )) $(( KBTOP + ROWPX * 7 / 2 )) 0.3     # 底行左半：撤销
flush
ui_dump
check "提示出现在键盘面板里" "yes" "$(ui_has_now text 此输入框不支持撤销)"
check "提示不改面板高度" "$top0" "$(panel_top)"
sleep 5
ui_dump
check "过时自己消失" "no" "$(ui_has_now text 此输入框不支持撤销)"
panel_back
reset_pad
