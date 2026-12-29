# 快捷输入的数字与设置（对应安卓 emu-cases/quick-input.sh [80]–[91]）。
# 触摸 `;`（n 上滑）进快捷输入要打开 ui.android.touch_quick_input；数字页的数字 / 句点 / 左列符号是「原样上屏」键，
# 快捷输入里它们要进缓冲。设置页部分（[87]–[91]）经设置 App 的 ArkUI 控件（滑块 / 拖动手柄 / 开关行）操作。

qi_swipe() { local kx="${KX[$1]}" ky="${KY[$1]}"; swipe_xy "$kx" "$ky" "$kx" $(( ky - ROWPX * 3 / 2 )) 1200 0.8; }
qi_pad9() { tap_key SYM; tap_cell 2 "${SYM_W[2]}" 0; sleep 0.4; }    # 字母层 → 123 层 → 九宫
qi_num() {    # 九宫数字键：1–9 按行列，0 在底行
    case "$1" in
        0) tap_cell 3 "$NUM_W" 2 ;;
        *) tap_cell $(( ($1 - 1) / 3 )) "$NUM_W" $(( ($1 - 1) % 3 + 1 )) ;;
    esac
}
qi_side() { ui_dump; local r; r="$(ui_find text "左列·$1" 1800 2800)"; [[ -n "$r" ]] || die "九宫左列找不到「$1」"; set -- $r; tap_xy "$1" "$2" 0.5; flush; }
qi_letters() { tap_cell 3 "$NUM_W" 1; tap_cell 3 "${SYM_W[3]}" 1; }   # 九宫底行「返回」回 123 层，123 层「返回」回字母层

# 设置页：快捷输入。滑块 / 拖动手柄 / 开关行都是 ArkUI 控件，dump 里有文字与 id
qs_type_man() {   # 回宿主页，进快捷输入打 man（不上屏）
    back_to_pad
    reset_pad
    qi_swipe n
    tap_keys m a n; sleep 0.8
}
qs_open() { settings_start input; ui_tap text 快捷输入; ui_tap text 快捷候选来源; sleep 1; }


section "[80] 快捷输入：已有重复上屏候选时，上滑数字进缓冲，算式空格上屏结果"
kb_cmd "kb:touch_quick_input=true"
reset_pad
tap_keys w q v b SPACE; sleep 0.5
check "前提：先上屏「你好」" "你好" "$(get_pad_text)"
qi_swipe n
qi_swipe q; qi_swipe w; qi_swipe k; qi_swipe e
check "上滑 1 2 * 3 都进缓冲，没有上屏" "你好" "$(get_pad_text)"
tap_key SPACE; sleep 0.6
check "空格上屏算式结果 12*3=36" "你好36" "$(get_pad_text)"

section "[81] 快捷输入：从工具栏进入，已有重复候选时上滑数字同样进缓冲"
kb_cmd "kb:toolbar_pins=keyboard~emoji~clipboard~text_edit~quick_input"
reset_pad
# 先上屏「你好」留下重复候选；退格删掉「好」后会按「你」再出联想，等它约 5 秒自动收起、工具栏露出来
tap_keys w q v b SPACE; sleep 0.5
tap_key BS; dsleep 6
check "前提：框里剩「你」" "你" "$(get_pad_text)"
tb_tap 5; sleep 0.6
qi_swipe q; qi_swipe w
check "上滑 1 2 没有把重复候选顶上屏" "你" "$(get_pad_text)"

section "[82] 普通五笔组码时上滑数字：首选上屏再接数字（不选词）"
kb_cmd "kbreset"
reset_pad
tap_keys a a
qi_swipe q
check_match "首选上屏 + 1" '^[\x{4e00}-\x{9fa5}]1$' "$(get_pad_text)"
qi_swipe w
check_match "无编码时上滑 2 原样上屏" '^[\x{4e00}-\x{9fa5}]12$' "$(get_pad_text)"

section "[83] 快捷输入：九宫数字页打 12+3 进缓冲（不顶重复候选上屏），空格上屏 15"
kb_cmd "kb:touch_quick_input=true"
reset_pad
tap_keys w q v b SPACE; sleep 0.5
check "前提：先上屏「你好」" "你好" "$(get_pad_text)"
qi_swipe n
qi_pad9
qi_num 1; qi_num 2; qi_side '+'; qi_num 3
check "九宫 1 2 + 3 都进缓冲，没有上屏" "你好" "$(get_pad_text)"
tap_cell 1 "$NUM_W" 4; sleep 0.6   # 九宫右列「空格」
check "空格上屏算式结果 12+3=15" "你好15" "$(get_pad_text)"
qi_letters

section "[84] 快捷输入：全键盘 123 层打 12-3.5（半角句点是原样上屏键）进缓冲，空格上屏 8.5"
reset_pad
tap_keys w q v b SPACE; sleep 0.5
qi_swipe n
tap_key SYM; sleep 0.4
tap_cell 0 "${SYM_W[0]}" 0; tap_cell 0 "${SYM_W[0]}" 1   # 1 2
tap_cell 1 "${SYM_W[1]}" 0                               # -
tap_cell 0 "${SYM_W[0]}" 2                               # 3
tap_cell 2 "${SYM_W[2]}" 6                               # 半角句点
tap_cell 0 "${SYM_W[0]}" 4                               # 5
check "123 层 1 2 - 3 . 5 都进缓冲，没有上屏" "你好" "$(get_pad_text)"
tap_cell 3 "${SYM_W[3]}" 3; sleep 0.6                    # 空格
check "空格上屏算式结果 12-3.5=8.5" "你好8.5" "$(get_pad_text)"
tap_cell 3 "${SYM_W[3]}" 1                               # 「返回」回字母层

section "[85] 无编码时九宫数字、句点、左列符号照旧原样上屏（中文模式句点不变「。」）"
reset_pad
qi_pad9
qi_num 1; tap_cell 3 "$NUM_W" 3; qi_num 2; qi_side '+'
check "原样上屏 1.2+" "1.2+" "$(get_pad_text)"
qi_letters

section "[86] 五笔组码时九宫数字：首选上屏再接数字（不选词）"
reset_pad
tap_keys a a
qi_pad9
qi_num 1
check_match "首选上屏 + 1" '^[\x{4e00}-\x{9fa5}]1$' "$(get_pad_text)"
qi_letters
kb_cmd "kbreset"

section "[87] 设置「输入 → 快捷输入 → 小数保留位数」拖到 2：快捷输入里 1/3 上屏 0.33"
kb_cmd "kb:touch_quick_input=true"
settings_start input
ui_tap text 快捷输入; sleep 1
ui_dump
read -r _ sly sl1 _ sl2 _ <<< "$(ui_find id '' 2>/dev/null)"
sl="$(python3 -I -c '
import sys, json
t = open(sys.argv[1], encoding="utf-8").read(); d = json.loads(t[t.index("{"):])
def w(n):
    a = n.get("attributes", {})
    if a.get("type") == "Slider":
        print(a["bounds"].replace("][", " ").strip("[]").replace(",", " ")); return True
    return any(w(c) for c in n.get("children", []))
w(d)' "$UIF")"
read -r x1 y1 x2 y2 <<< "$sl"
[[ -n "$x2" ]] || die "快捷输入页找不到小数位数滑块"
qy=$(( (y1 + y2) / 2 ))
# 0–6 七档：从最右（出厂 6）拖到 2/6 处（滑块两端有圆头内缩，按轨道 0.05–0.95 估）
tx=$(( x1 + (x2 - x1) * 2 / 6 ))
swipe_xy $(( x2 - 30 )) "$qy" "$tx" "$qy" 600 1.2; flush
ui_dump
check "滑块值 = 2" "yes" "$([[ "$(python3 -I -c '
import sys, json
t = open(sys.argv[1], encoding="utf-8").read(); d = json.loads(t[t.index("{"):]); o = []
def w(n):
    a = n.get("attributes", {})
    if a.get("type") == "Slider": o.append(a.get("text", ""))
    for c in n.get("children", []): w(c)
w(d); print(o[0] if o else "")' "$UIF")" == 2.0* ]] && echo yes || echo no)"
sleep 1.5
back_to_pad
reset_pad
tap_keys w q v b SPACE; sleep 0.5
qi_swipe n
tap_key SYM; sleep 0.4
tap_cell 0 "${SYM_W[0]}" 0; tap_cell 1 "${SYM_W[1]}" 1; tap_cell 0 "${SYM_W[0]}" 2   # 1 / 3
tap_cell 3 "${SYM_W[3]}" 3; sleep 0.6                                                # 空格
check "1/3 按两位小数上屏" "你好0.33" "$(get_pad_text)"
tap_cell 3 "${SYM_W[3]}" 1
# 还原：拖回最右（6）
settings_start input
ui_tap text 快捷输入; sleep 1
swipe_xy $(( x1 + (x2 - x1) * 2 / 6 )) "$qy" $(( x2 + 30 )) "$qy" 600 1.2; flush
sleep 1.5

section "[88] 快捷候选来源：把「英文」拖到「拼音」之前，快捷输入 man 空格上屏英文"
qs_type_man
tap_key SPACE; sleep 0.6
check_match "前提：出厂拼音在英文前，空格上屏汉字" '^[\x{4e00}-\x{9fa5}]+$' "$(get_pad_text)"
qs_open
ui_dump
read -r ex ey _ <<< "$(ui_find id 'quickHandle:english')"
read -r _ py _ <<< "$(ui_find id 'quickHandle:$primary_pinyin')"
[[ -n "$ey" && -n "$py" ]] || die "找不到来源拖动手柄"
# 慢拖：按住手柄上移一整行（越过拼音那行的一半即换位），抬手保存
drag_xy "$ex" "$ey" "$ex" $(( py - 30 )) 300
sleep 1.5
ui_dump
check "英文排到拼音之前" "yes" "$(python3 -I -c '
import sys, json
t = open(sys.argv[1], encoding="utf-8").read(); d = json.loads(t[t.index("{"):]); ys = {}
def w(n):
    a = n.get("attributes", {})
    i = a.get("id", "")
    if i in ("quickHandle:english", "quickHandle:$primary_pinyin"):
        b = a["bounds"].replace("][", ",").strip("[]").split(","); ys[i] = int(b[1])
    for c in n.get("children", []): w(c)
w(d); print("yes" if ys.get("quickHandle:english", 9e9) < ys.get("quickHandle:$primary_pinyin", 0) else "no")' "$UIF")"
qs_type_man
tap_key SPACE; sleep 0.6
check "英文在前：空格上屏 man" "man" "$(get_pad_text)"

section "[89] 快捷候选来源：关掉「英文」后快捷输入里不再出英文候选"
qs_open
ui_tap text 英文; sleep 1.2
qs_type_man
check "关掉英文后候选里没有 man" "no" "$(cand_texts | grep -qE '^man(，|$)' && echo yes || echo no)"
tap_key SPACE; sleep 0.6
check_match "空格上屏汉字" '^[\x{4e00}-\x{9fa5}]+$' "$(get_pad_text)"

section "[90] 快捷候选来源：恢复默认（弹框确认）回到出厂来源与顺序"
qs_open
ui_tap_scroll text 恢复默认 4
ui_tap text 恢复; sleep 1.5
qs_type_man
tap_key SPACE; sleep 0.6
check_match "恢复后拼音在前：空格上屏汉字" '^[\x{4e00}-\x{9fa5}]+$' "$(get_pad_text)"

section "[91] 快捷候选来源：打开「快捷输入历史」才出现「历史条数上限」"
qs_open
check "历史关着：没有历史条数上限" "no" "$(ui_has_now text 历史条数上限)"
ui_tap_scroll text 快捷输入历史 4
sleep 1
ui_scroll
ui_dump
check "历史开着：出现历史条数上限" "yes" "$(ui_has_now text 历史条数上限)"
# 还原：恢复默认
ui_tap_scroll text 恢复默认 4
ui_tap text 恢复; sleep 1.5
back_to_pad
kb_cmd "kbreset"
reset_pad
