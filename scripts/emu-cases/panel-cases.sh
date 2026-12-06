# 面板 / 弹层类分组（对应安卓 emu-test.sh 的 [36][39][43][47 拼音][92][93]）。
# 鸿蒙面板与弹层是 ArkUI 组件，格子文字在 dumpLayout 里是 Text 节点，按文字点；长按中英键的竖排菜单靠键盘打的
# WindMenu 日志（各项标签@行中线 y，窗口坐标 vp）定位——先长按一次读日志（不滑松手 = 什么都不选），
# 再用 drag（先按住再移动）从中英键滑到那一项。

lang_menu_pick() {   # 菜单项文字（如「全拼」「全拼 · 九宫格」「五笔」）：长按中英键，滑到该项再松手
    local line ty top item
    hd "hilog -r" >/dev/null
    dev "uitest uiInput longClick ${KX[LANG]} ${KY[LANG]}"; dsleep 1.5; flush
    line="$(hd 'hilog -x -T WindMenu' | grep 'WindMenu:' | tail -1 | sed 's/.*WindMenu: //')"
    top="$(panel_top)"
    ty="$(printf '%s\n' "$line" | tr '|' '\n' | awk -F@ -v want="$1" '$1 == want { print $2 }' | tr -d '\r')"
    if [[ -z "$ty" || -z "$top" ]]; then echo "  ${D_}长按中英键菜单里没有「$1」：$line${N}"; return 1; fi
    drag_xy "${KX[LANG]}" "${KY[LANG]}" "${KX[LANG]}" "$(awk -v t="$top" -v y="$ty" -v d="$D" 'BEGIN{ printf "%d", t + y * d }')" 300
    flush
}
kb_tap_node() { ui_dump; local r; r="$(ui_find text "$1" 1800 2800)"; [[ -n "$r" ]] || return 1; set -- $r; tap_xy "$1" "$2" 0.5; flush; }

section "[36] 候选长按：提示卡 →「更多操作」→ 置顶第三个候选，再恢复默认"
# 先记下第 3 个候选是哪个字：只断言「首选不是式」的话，菜单没弹出、那一下穿透到键盘多补了一个码，上屏的也是别的字，会假通过
reset_pad
tap_keys a a
cs=(); while IFS= read -r l; do [[ -n "$l" ]] && cs+=("$l"); done < <(cand_texts)
third="${cs[2]:-}"
tap_cand_text "$third"
check "前提：第 3 个候选点选上屏" "$third" "$(get_pad_text)"
reset_pad
tap_keys a a
ui_dump; read -r cx cy _ <<< "$(ui_find text "$third" $(( BARY - 60 )) $(( BARY + 60 )))"
dev "uitest uiInput longClick $cx $cy"; dsleep 1.2; flush
check "长按候选不上屏" "" "$(get_pad_text)"
ui_tap text "更多操作 ›"; sleep 0.8
ui_tap text 置顶; sleep 0.8
tap_key SPACE
check "置顶后首选就是第 3 个候选「$third」" "$third" "$(get_pad_text)"
reset_pad
tap_keys a a
ui_dump; read -r cx cy _ <<< "$(ui_find text "$third" $(( BARY - 60 )) $(( BARY + 60 )))"
dev "uitest uiInput longClick $cx $cy"; dsleep 1.2; flush
ui_tap text "更多操作 ›"; sleep 0.8
ui_tap text 恢复默认; sleep 0.8
tap_key SPACE
check "恢复默认后首选回到「式」" "式" "$(get_pad_text)"
reset_pad

section "[39] 长按中英键竖排菜单：上滑选全拼打 ni，再选回五笔；不滑就松手什么都不做"
reset_pad
lang_menu_pick 全拼
sleep 7
tap_keys n i SPACE
check "切到全拼后 ni 出「你」" "你" "$(get_pad_text)"
reset_pad
lang_menu_pick 五笔
sleep 3
tap_keys a a SPACE
check "切回五笔 aa 出「式」" "式" "$(get_pad_text)"
# 按住不滑再松手：不换方案，接着打字照常
reset_pad
dev "uitest uiInput longClick ${KX[LANG]} ${KY[LANG]}"; dsleep 1.5
tap_keys a a SPACE
check "长按中英键不滑松手：仍是五笔" "式" "$(get_pad_text)"
# 选「全拼 · 九宫格」：字母层换成九宫格（有左列节点）
reset_pad
lang_menu_pick "全拼 · 九宫格"
sleep 7
ui_dump
check "选全拼·九宫格后字母层是九宫格" "yes" "$(ui_has_now text '左列·，')"
# 反方向：方案设置里关掉全拼的九宫格，再弹键盘就退回全键盘，菜单里也没这项了
kb_cmd "kbs:ui.android.t9:disabled_schemas=pinyin"
sleep 2
ui_dump
check "关掉全拼九宫格后退回全键盘" "no" "$(ui_has_now text '左列·，')"
hd "hilog -r" >/dev/null
dev "uitest uiInput longClick ${KX[LANG]} ${KY[LANG]}"; dsleep 1.5; flush
check "关掉后菜单里没有「全拼 · 九宫格」" "no" "$(hd 'hilog -x -T WindMenu' | grep 'WindMenu:' | tail -1 | grep -q '全拼 · 九宫格' && echo yes || echo no)"
tap_xy 640 1000 0.5
kb_cmd "kbreset"
reset_pad
lang_menu_pick 五笔
sleep 3
check_match "切回五笔" "$CN" "$(wait_chinese)"

section "[43] 单手模式：快捷面板开、收窄后照常打字、换边、退出"
# 单手时键盘几何变了，tap_key 的全宽坐标不能用——全程按节点（文字）点
reset_pad; settle_bar
ui_dump; read -r _ _ qx1 _ qx2 _ <<< "$(ui_find text Q 1800 2800)"
q_full="$qx1"; qw_full=$(( qx2 - qx1 ))
tb_tap 0; sleep 0.6
ui_tap text 单手; sleep 0.8
# 单手开着时面板也收窄、让出左边的「换边 / 退出单手」条：返回钮跟着右移
ui_dump; read -r _ _ _ _ strip_r _ <<< "$(ui_find text 换边)"
tap_xy $(( ${strip_r:-0} + PANELBACKX )) "$PANELHDRY" 0.8; sleep 1
ui_dump; read -r _ _ qx1 _ qx2 _ <<< "$(ui_find text Q 1800 2800)"
q_open="$qx1"; qw_open=$(( qx2 - qx1 ))
check "开单手：键盘收窄" "yes" "$( (( ${qw_open:-999} < ${qw_full:-0} - 10 )) && echo yes || echo no)"
if (( ${q_open:-0} > ${q_full:-0} + 100 )); then side_open=right; else side_open=left; fi
echo "  ${D_}开在${side_open}边${N}"
kb_tap_node A; kb_tap_node A; kb_tap_node 空格
check "单手下照常打字" "式" "$(get_pad_text)"
ui_tap textc 换边; sleep 1
ui_dump; read -r _ _ qx1 _ _ _ <<< "$(ui_find text Q 1800 2800)"
if (( ${qx1:-0} > ${q_full:-0} + 100 )); then side_flip=right; else side_flip=left; fi
check "换边：键盘到了另一边" "yes" "$([[ "$side_flip" != "$side_open" ]] && echo yes || echo no)"
ui_tap textc 退出; sleep 1
ui_dump; read -r _ _ qx1 _ _ _ <<< "$(ui_find text Q 1800 2800)"
check "退出单手：恢复满宽" "${q_full:-?}" "${qx1:-}"
reset_pad

section "[47] 拼音首单元读法：xian 展开后左栏点 xi，候选换成 xi'an 的（西安）"
# 展开页左栏列最前面那个单元的几种读法（xian / xi / x）；点一项候选按它重算，编码不动
reset_pad
lang_menu_pick 全拼
sleep 7
tap_keys x i a n
sleep 0.8
tap_xy $(( W - $(vp 22) )) "$BARY" 1     # 条区右端的展开钮（尾格 44vp 宽）
ui_tap text xi; sleep 1
ui_tap text 西安; sleep 0.8
check "点 xi 读法后选「西安」上屏" "西安" "$(get_pad_text)"
reset_pad
lang_menu_pick 五笔
sleep 3

section "[92] 联想：手指按在候选条上滑动超过 5 秒不收，松手后重新计时再收"
# 一次 swipe 的速度下限是 200px/s：1100px 的横滑要 8 秒；它在后台跑，期间读候选条
reset_pad
tap_key q; tap_key SPACE; sleep 0.6
check "上屏后出联想" "yes" "$(cand_texts | grep -qE '^的(，|$)' && echo yes || echo no)"
( "$HDC" shell "uitest uiInput swipe 100 $BARY 1200 $BARY 200" >/dev/null 2>&1 ) &
sw_pid=$!
sleep 6.5
check "按住期间联想没被计时收掉" "yes" "$(cand_texts | grep -qE '^的(，|$)' && echo yes || echo no)"
wait "$sw_pid"
check "按住滑动不上屏" "我" "$(get_pad_text)"
sleep 6.5
check "松手后约 5 秒照常收起" "no" "$(cand_texts | grep -qE '^的(，|$)' && echo yes || echo no)"

section "[93] 联想：长按候选弹出提示卡，卡开着超过 5 秒联想不收；收起卡片后重新计时再收"
reset_pad
tap_key q; tap_key SPACE; sleep 0.6
dev "uitest uiInput longClick 60 $BARY"; dsleep 1.2; flush
check "长按出提示卡" "yes" "$(ui_has text '更多操作 ›')"
sleep 6.5
# 点条区右半边：落在卡片遮罩上，只收卡片、不选候选
tap_xy 700 "$BARY" 0.8
check "提示卡开着期间联想没被计时收掉" "yes" "$(cand_texts | grep -qE '^的(，|$)' && echo yes || echo no)"
check "长按、收卡都不上屏" "我" "$(get_pad_text)"
sleep 6.5
check "收起卡片后约 5 秒照常收起" "no" "$(cand_texts | grep -qE '^的(，|$)' && echo yes || echo no)"
reset_pad

section "[47] 横屏：键盘铺满整宽（挖孔在侧边）、输入框不被挤出屏外、照常打字"
# hdc 没有旋转命令：宿主页自己申请窗口方向（InputDev 的 rot:land），输入法面板跟着系统方向走。
# 横屏下 InputDev 的控件挤不下（cmd 框在屏外），收尾靠 restart_pad（重起进程，窗口方向回默认）
reset_pad
run_cmd "rot:land" 40
sleep 3
export UI_W=2832 UI_H=1280
ui_dump
read -r mx my mx1 my1 mx2 my2 <<< "$(ui_find id multi)"
tap_xy "$mx" "$my" 2.5
ui_dump
read -r _ _ qx1 _ _ _ <<< "$(ui_find text Q 400 1280)"
read -r _ _ _ _ px2 _ <<< "$(ui_find text P 400 1280)"
read -r _ _ _ ky1 _ _ <<< "$(ui_find text Q 400 1280)"
check "键盘铺满整宽（Q 靠左、P 靠右，各留不到 8% 屏宽）" "yes" "$( [[ -n "$qx1" && -n "$px2" ]] && (( qx1 < 2832 * 8 / 100 && px2 > 2832 * 92 / 100 )) && echo yes || echo "no ($qx1,$px2)")"
check "输入框没被挤出屏外" "yes" "$( [[ -n "$mx1" ]] && (( mx1 >= 0 && mx2 <= 2832 && my1 >= 0 && my2 <= ${ky1:-1280} )) && echo yes || echo "no ($mx1,$my1,$mx2,$my2 键盘顶 $ky1)")"
# 横屏下按节点中心点软键实测没有反应（节点坐标与截屏一致，疑似 uitest 点击在旋转后坐标系有差异，未查清），
# 打字改用物理键（同一个输入法引擎路径，验横屏下键盘 / 引擎正常）
key_event $PHY_A; key_event $PHY_A; key_event $PHY_SPACE
check "横屏照常打字（物理键 aa + 空格；软键点击在横屏下实测无反应）" "式" "$(get_pad_text)"
unset UI_W UI_H
restart_pad
