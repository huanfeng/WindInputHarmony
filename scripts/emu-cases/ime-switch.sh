# 切换输入法：键盘里自己画的卡片，列系统里已启用的输入法（被 emu-test.sh source）。
# 安卓弹系统选择框，鸿蒙的系统选择框接口已废弃，这组是鸿蒙独有的。

section "[100] 切换输入法：长按中英键选「切换输入法」，卡片列出已启用的输入法与系统设置入口"
reset_pad
lang_menu_pick 切换输入法
sleep 1
check "卡片里有本输入法" "yes" "$(ui_has text 清风输入法)"
check "卡片里有「输入法设置」" "yes" "$(ui_has text 输入法设置)"
# 「输入法设置」去系统设置的输入法页：启用列表与默认输入法都在那里
ui_tap text 输入法设置
sleep 3
check "跳到系统的输入法管理页" "yes" "$(ui_has text 输入法管理)"
check "页里有「默认输入法」" "yes" "$(ui_has text 默认输入法)"
hd "aa force-stop com.huawei.hmos.settings" >/dev/null
restart_pad

section "[100a] 设置首页的「启用输入法」「切换输入法」都去系统的输入法管理页"
for row in 启用输入法 切换输入法; do
    settings_start
    ui_tap text "$row"
    sleep 3
    check "点「$row」：跳到系统的输入法管理页" "yes" "$(ui_has text 输入法管理)"
    hd "aa force-stop com.huawei.hmos.settings" >/dev/null
done
restart_pad

section "[100b] 切换输入法：在卡片里点别的输入法，系统当前输入法换成它"
reset_pad
lang_menu_pick 切换输入法
sleep 1
ui_tap text 小艺输入法
sleep 2
check_match "当前输入法换成了小艺输入法" 'com\.huawei\.hmos\.inputmethod' "$(hd 'ime -g')"
hd "ime -s $PKG" >/dev/null
sleep 2
restart_pad
