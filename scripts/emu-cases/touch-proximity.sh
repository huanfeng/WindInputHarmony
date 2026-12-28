# 邻键纠错：触点偏向相邻键时，候选里补上按相邻键读出的词（被 emu-test.sh source；与安卓
# scripts/emu-cases/touch-proximity.sh 的 [101] 同编号、同断言）。
#
# 这组用例对落点的精度有要求（按在正中与按偏半个键是两种结果），不用 key_center 的推算坐标：
# 从界面节点读每个键的真实边界。核心侧同名用例见 wind-mobile 的 touch_tests.rs。

tp_tap() {   # key [dx_permille]：点在 key 的真实中心，横向偏 dx_permille/1000 个键距；先 ui_dump
    local r
    r="$(ui_find text "${1^^}" $(( BARY + MAINROW / 2 )))"
    [[ -n "$r" ]] || die "键盘上找不到字母键 ${1^^}"
    set -- $r "${2:-0}"
    tap_xy $(( $1 + W / 10 * $7 / 1000 )) "$2" 0.4
}
tp_has() {   # 文字：此刻界面上有没有（不等待）→ yes / no
    ui_dump
    [[ -n "$(ui_find text "$1")" ]] && echo yes || echo no
}
tp_cand_has() { cand_texts | tr '，' '\n' | grep -qxF "$1" && echo yes || echo no; }

# 想打 hao、h 按到了 g 键靠 h 的那条边上：键盘仍判 g，编码是 gao，但候选里要有「好」。
# 按在 g 键正中则不出——打得准的键不被纠。
section "[101] 邻键纠错：h 按偏到 g 键边上，gao 的候选里有「好」；按正则没有"
reset_pad
lang_menu_pick 全拼
sleep 7
ui_dump
tp_tap g 420; tp_tap a; tp_tap o
flush; sleep 0.8
check "g 偏右 + a + o：候选里有「好」" "yes" "$(tp_cand_has 好)"
check "「高」仍在候选里" "yes" "$(tp_cand_has 高)"
# 展开页左栏把两种读法分开列：全部 / gao / hao。点 gao 只剩没纠错的，点 hao 只剩纠出来的。
tap_xy $(( W - $(vp 22) )) "$BARY" 1     # 条区右端的展开钮
flush; sleep 1
check "展开页左栏有「全部」" "yes" "$(ui_has text 全部)"
check "展开页左栏有「hao」" "yes" "$(ui_has text hao)"
# 编码栏里也有一个「gao」：左栏的 gao 夹在「全部」与「hao」之间，按位置点
read -r ax ay _ _ _ ab <<< "$(ui_find text 全部)"
read -r _ _ _ ht _ _ <<< "$(ui_find text hao)"
tap_xy "$ax" $(( (ab + ht) / 2 )) 1
flush
check "点 gao：候选里没有「好」" "no" "$(tp_has 好)"
check "点 gao：候选里有「高」" "yes" "$(tp_has 高)"
ui_tap text hao; sleep 1
check "点 hao：候选里没有「高」" "no" "$(tp_has 高)"
ui_tap text 好; sleep 0.8
check "只看 hao 时点「好」上屏的是「好」" "好" "$(get_pad_text)"
reset_pad
ui_dump
tp_tap g; tp_tap a; tp_tap o
flush; sleep 0.8
check "g 按在正中：候选里没有「好」" "no" "$(tp_cand_has 好)"
reset_pad
lang_menu_pick 五笔
sleep 3
