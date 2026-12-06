# 快捷面板「编辑工具栏」（对应安卓 emu-cases/toolbar-edit.sh）。
# 编辑态顶部是工具栏预览：每个常驻项右上角一个 ⊖（dump 里文字「−」），按住拖动换位；下方网格能常驻的格子右上角
# ＋ / ✓（文字「+」「✓」）。预览与徽章没有文字描述节点，按它们的版面关系换算：徽章在格标签中心 (+102, −99) px 处，
# 预览槽中心在 ⊖ 徽章 (−71, +75) px 处。判据看配置文件里的 toolbar_pins（顺序即工具栏顺序）。

te_pins() {   # 配置里的常驻串（没写过 = 出厂默认）
    local v
    v="$(read_file mobile/keyboard.toml | grep -E '^[[:space:]]*toolbar_pins[[:space:]]*=' | sed -E 's/^[^"]*"([^"]*)".*/\1/')"
    echo "${v:-keyboard,emoji,clipboard,text_edit}"
}
te_minus() {   # 第 k 个（0 起）⊖ 徽章中心 "x y"；先读界面（拖动刚落下时页面在重建，没读到就再试）
    local i r
    for ((i = 0; i < 4; i++)); do
        r="$(te_minus_once "$1")"
        [[ -n "$r" ]] && { echo "$r"; return; }
        sleep 0.8
    done
}
te_minus_once() {
    ui_dump
    python3 -I -c '
import sys, json
k = int(sys.argv[1])
t = open(sys.argv[2], encoding="utf-8").read()
d = json.loads(t[t.index("{"):])
hit = []
def walk(n):
    a = n.get("attributes", {})
    if a.get("text") == "−" and a.get("type") == "Text":
        x1, y1, x2, y2 = [int(v) for v in a["bounds"].replace("][", ",").strip("[]").split(",")]
        hit.append(((x1 + x2) // 2, (y1 + y2) // 2))
    for c in n.get("children", []): walk(c)
walk(d)
hit.sort()
if k < len(hit): print(hit[k][0], hit[k][1])
' "$1" "$UIF"
}
te_drag() {   # 把第 $1 个预览槽拖到第 $2 个预览槽的位置（0 起）
    local fx fy tx ty
    read -r fx fy <<< "$(te_minus "$1")"; read -r tx ty <<< "$(te_minus "$2")"
    [[ -n "$fx" && -n "$tx" ]] || { [[ -n "${TE_DEBUG:-}" ]] && { cp "$UIF" /tmp/claude-1000/w/te-fail.json; "$HDC" shot /tmp/claude-1000/w/te-fail.jpeg; }; echo "  ${D_}找不到预览槽 $1 / $2（⊖ 共 $(ui_dump; ui_find text − >/dev/null; grep -o '\\u2212\|−' "$UIF" | wc -l) 个）${N}"; return 1; }
    drag_xy $(( fx - 71 )) $(( fy + 75 )) $(( tx - 71 )) $(( ty + 75 )) 600
    sleep 1
}
te_grid_badge() {   # 网格格标签 → 它右上角徽章（＋/✓）点一下；格子刚重排时没读到就再试
    local r i
    for ((i = 0; i < 4; i++)); do
        ui_dump
        r="$(ui_find text "$1" 1900 2800)"
        [[ -n "$r" ]] && break
        sleep 0.8
    done
    [[ -n "$r" ]] || { [[ -n "${TE_DEBUG:-}" ]] && { cp "$UIF" /tmp/claude-1000/w/te-fail2.json; "$HDC" shot /tmp/claude-1000/w/te-fail2.jpeg; }; echo "  ${D_}网格里没有「$1」${N}"; return 1; }
    set -- $r; tap_xy $(( $1 + 102 )) $(( $2 - 99 )) 1; flush
}
te_open() { reset_pad; settle_bar; tb_tap 0; sleep 0.8; ui_tap text 编辑工具栏; sleep 0.8; }

section "[62] 编辑工具栏：预览按顺序显示、拖动换位（往后、往前）"
# 读配置要走宿主页的命令通道，会把键盘（连同编辑面板）收掉：每次读完重新 te_open 进编辑态
kb_cmd "kb:toolbar_pins=emoji~clipboard~text_edit"
te_open
check "预览里三个常驻项（三个 ⊖）" "3" "$(ui_dump; python3 -I -c '
import sys, json
t = open(sys.argv[1], encoding="utf-8").read(); d = json.loads(t[t.index("{"):]); c = [0]
def w(n):
    a = n.get("attributes", {})
    if a.get("text") == "\u2212": c[0] += 1
    for k in n.get("children", []): w(k)
w(d); print(c[0])' "$UIF")"
te_drag 0 2
check "第一项拖到第三位：配置随之保存" "clipboard,text_edit,emoji" "$(te_pins)"
te_open
te_drag 2 0
check "末项拖回第一位" "emoji,clipboard,text_edit" "$(te_pins)"

section "[63] 编辑工具栏：⊖ 移除、＋ 加入（排到末尾）"
kb_cmd "kb:toolbar_pins=emoji~clipboard~text_edit"
te_open
read -r mx my <<< "$(te_minus 1)"      # 第二项 = 剪贴板
tap_xy "$mx" "$my" 1; flush
check "⊖ 移除：配置里去掉" "emoji,text_edit" "$(te_pins)"
te_open
te_grid_badge 剪贴板
check "＋ 加入：排到末尾" "emoji,text_edit,clipboard" "$(te_pins)"

section "[64] 编辑工具栏：满 5 个拒绝再加；完成后工具栏照新顺序摆"
kb_cmd "kb:toolbar_pins=emoji~text_edit~clipboard"
te_open
te_grid_badge 无痕
te_grid_badge 快捷输入
te_grid_badge 临时拼音          # 已满 5 个：这一下应被拒绝（编辑态里网格的 ＋ 还在）
ui_tap text 完成; sleep 0.8
panel_back; sleep 0.8
check "加到 5 个，满了之后再点 ＋ 不加" "emoji,text_edit,clipboard,incognito,quick_input" "$(te_pins)"
# 工具栏按新顺序摆：第 1 项是表情、第 2 项是文本编辑
reset_pad; settle_bar
tb_tap 2; sleep 0.8
check "工具栏第 2 项是「文本编辑」（新顺序）" "yes" "$(ui_has text 编辑)"
panel_back
kb_cmd "kbreset"
reset_pad
