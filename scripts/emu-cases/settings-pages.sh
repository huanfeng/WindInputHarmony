# 设置页类分组：[38] 层级、[46] 命令短语、[65]–[67] 数字键盘符号、[76]–[78] 关于 / 高级
# （对应安卓 emu-test.sh 与 emu-cases/numpad-side.sh、release-prep.sh）。
# 设置 App 是 ArkUI 原生控件：文字、id 在 uitest dumpLayout 里，按文字 / id 点；设置页与宿主页是 EntryAbility 的两个页面，
# 切换要重起进程（settings_start / back_to_pad）。

# 数字键盘符号（键盘配置里的 number_side_symbols，项之间 \n）
NS_DEFAULTS='+|-|*|/|%|=|,|:|@|#|(|)'
ns_cfg() {   # 配置里的列表，项之间用 | 连（没写过这个键 = 「默认」）
    local line
    line="$(read_file mobile/keyboard.toml | grep -E '^[[:space:]]*number_side_symbols[[:space:]]*=')"
    [[ -n "$line" ]] || { echo 默认; return; }
    printf '%s' "$line" | sed -E 's/^[^"]*"(.*)"[^"]*$/\1/; s/\\n/|/g'
}
ns_ids() {   # 设置页列表里的符号（id「sym:X」按纵坐标先后），用空格连
    ui_dump
    python3 -I -c '
import sys, json
t = open(sys.argv[1], encoding="utf-8").read(); d = json.loads(t[t.index("{"):]); o = []
def w(n):
    a = n.get("attributes", {})
    i = a.get("id", "")
    if i.startswith("sym:"):
        b = a["bounds"].replace("][", ",").strip("[]").split(",")
        o.append((int(b[1]), i[4:]))
    for c in n.get("children", []): w(c)
w(d)
print(" ".join(s for _, s in sorted(o)))' "$UIF"
}
ns_ids_scroll() {   # 列表长（12 项），分两屏读：顶上 + 翻到底，合并去重保持先后
    local a b
    swipe_xy 640 900 640 2300 3000 0.8; flush; a="$(ns_ids)"
    ui_scroll; ui_scroll; ui_scroll; b="$(ns_ids)"
    python3 -I -c '
import sys
seen = []
for t in (sys.argv[1] + " " + sys.argv[2]).split(" "):
    if t != "" and t not in seen: seen.append(t)
print(" ".join(seen))' "$a" "$b"
}
ns_ids_scroll_top() { swipe_xy 640 900 640 2300 3000 0.8; flush; ns_ids_scroll; }
ns_side() {   # 键盘左列露出来的格子，按上下先后，用空格连
    ui_dump
    python3 -I -c '
import sys, json
t = open(sys.argv[1], encoding="utf-8").read(); d = json.loads(t[t.index("{"):]); o = []
def w(n):
    a = n.get("attributes", {})
    tx = a.get("text", "")
    if a.get("type") == "Text" and (tx.startswith("左列·") or tx == "自定义"):
        b = a["bounds"].replace("][", ",").strip("[]").split(",")
        if int(b[1]) > 1800: o.append((int(b[1]), tx.replace("左列·", "")))
    for c in n.get("children", []): w(c)
w(d)
print(" ".join(s for _, s in sorted(o)))' "$UIF"
}
ns_numpad() {   # 宿主页里从 123 层「1234」进九宫格
    back_to_pad
    reset_pad
    tap_key SYM; tap_cell 2 "${SYM_W[2]}" 0
    sleep 0.8
}


section "[38] 设置页层级：首页 → 方案 → 五笔 → 上屏 → 返回；词库 → 我的词条、词库统计；联想学习数据"
# 设置页分了两层（方案 / 输入按组进二级页，词库拆成入口），返回走系统返回。只验「点得进、退得回、每层该有的东西在」，不验视觉。
settings_start
check "首页有「开始使用」" "yes" "$(ui_has text 开始使用)"
ui_tap_scroll text 方案
check "方案页有方案列表与高级入口" "yes" "$(ui_has_scroll text 高级)"
ui_tap id "schemeGear:五笔"; sleep 1.2
check "方案设置页有分组入口" "yes" "$(ui_has text 上屏)"
ui_tap text 上屏; sleep 1
check "分组页直接列出开关" "yes" "$(ui_has text 全码唯一自动上屏)"
ui_back; ui_back; ui_back
check "返回三层回到首页" "yes" "$(ui_has text 开始使用)"
ui_tap_scroll text 词库
ui_tap text 我的词条; sleep 1.2
check "我的词条页有清空入口" "yes" "$(ui_has textc 清空)"
ui_back; sleep 1
ui_tap text 词库统计; sleep 3
check "词库统计出各词库分行" "yes" "$(ui_has textc 各词库)"
ui_back; ui_back; sleep 1
ui_tap_scroll text 输入
ui_tap text 默认状态; sleep 1
ui_tap text 初始语言模式; sleep 1
check "下拉项点开不崩、列出选项" "yes" "$(ui_has text 英文)"
ui_back; sleep 1
check "返回先收起下拉，仍在本页" "yes" "$(ui_has text 初始字符宽度)"
ui_back; sleep 1
ui_tap_scroll text 联想输入 4; sleep 1.2
ui_scroll; ui_scroll
check "联想输入页有「清空联想学习」" "yes" "$(ui_has textc 清空联想学习)"
back_to_pad

section "[46] 命令短语：打开出厂关闭的时间戳 tmts，打出来，再恢复默认"
# 时间戳出厂关闭，设置页「词库 → 命令短语」能打开。系统短语按组列：点进「日期时间」组找 tmts，要翻好几屏
phrases_open() { settings_start dict 命令短语; sleep 1; }
phrases_open_datetime() {
    phrases_open
    ui_tap_scroll text 日期时间 8 || die "命令短语页找不到「日期时间」组"
    sleep 1
    [[ "$(ui_has text '启用「日期时间」')" == yes ]] || die "没进到「日期时间」组"
}
phrases_restore_defaults() {
    phrases_open
    ui_tap_scroll text 系统短语恢复默认 8 || die "找不到「系统短语恢复默认」"
    sleep 1
    ui_tap text 恢复; sleep 1.5      # 确认框
}
phrases_restore_defaults
phrases_open_datetime
ui_tap_scroll id "phraseToggle:tmts" 30 || die "「日期时间」组里找不到 tmts"
sleep 1
back_to_pad
reset_pad
tap_keys t m t s SPACE
check_match "打开后 tmts 上屏 10 位时间戳" '^[0-9]{10}$' "$(get_pad_text)"
phrases_restore_defaults
back_to_pad
reset_pad
tap_keys t m t s SPACE
check_match "恢复默认后 tmts 不再出时间戳" '^[^0-9]*$' "$(get_pad_text)"
# 整组开关：关掉「日期时间」后 date 不再出日期，恢复默认连组开关一起开回来
phrases_open_datetime
ui_tap text '启用「日期时间」'; sleep 1
back_to_pad
reset_pad
tap_keys d a t e SPACE
check_match "整组关闭后 date 不出日期" '^[^0-9]*$' "$(get_pad_text)"
phrases_restore_defaults
back_to_pad
reset_pad
tap_keys d a t e SPACE
check_match "恢复默认后 date 又出日期" '[0-9]{4}' "$(get_pad_text)"
reset_pad

section "[65] 数字键盘符号：设置页删除、拖动排序，键盘左列跟着变"
kb_cmd "kbreset"
settings_start keyboard 数字键盘符号
check "设置页列出厂列表" "+ - * / % = , : @ # ( )" "$(ns_ids)"
ui_tap id "del:+"; sleep 1.5
check "删除：列表去掉「+」" "- * / % = , : @ # ( )" "$(ns_ids)"
ui_dump
read -r fx fy _ <<< "$(ui_find id 'drag:/')"
read -r _ ty _ <<< "$(ui_find id 'drag:-')"
drag_xy "$fx" "$fy" "$fx" "$ty" 300
sleep 1.5
check "第 3 项拖到第 1 位：列表其余项让位" "/ - * % = , : @ # ( )" "$(ns_ids)"
back_to_pad
check "设置页的改动写进配置（删除 + 拖动）" '/|-|*|%|=|,|:|@|#|(|)' "$(ns_cfg)"
ns_numpad
check "键盘左列按新列表排" "/ - * %" "$(ns_side | cut -d' ' -f1-4)"
kb_tap_node "左列·/"
check "点左列新的第 1 格上屏" "/" "$(get_pad_text)"

section "[66] 数字键盘符号：添加（重复拒绝、排到末尾）；恢复默认弹框确认"
ns_type_one() {   # 点添加框，用本输入法 123 层打一个「1」，收起键盘，点添加
    ui_tap id symbolInput; sleep 1.2
    tap_key SYM; tap_cell 0 "${SYM_W[0]}" 0
    dev "uitest uiInput keyEvent Back"; dsleep 1; flush
    ui_tap_scroll id symbolAdd 6
    sleep 1.2
}
settings_start keyboard 数字键盘符号
ui_scroll; ui_scroll; ui_scroll
ns_type_one
ui_dump
check "添加：排到末尾" "yes" "$([[ "$(ns_ids_scroll)" == *" 1" ]] && echo yes || echo no)"
ns_type_one
check "重复的拒绝并提示" "yes" "$(ui_has textc '已有「1」')"
back_to_pad
check "添加后配置：排到末尾，重复的不写进去" '/|-|*|%|=|,|:|@|#|(|)|1 1' "$(ns_cfg) $(ns_cfg | tr '|' '\n' | grep -cx 1)"
settings_start keyboard 数字键盘符号
ui_scroll; ui_scroll; ui_scroll
ui_tap_scroll text 恢复默认 6
sleep 1
check "恢复默认先弹确认框" "yes" "$(ui_has text 恢复)"
ui_tap text 恢复; sleep 1.5
check "确认后写回出厂列表" "+ - * / % = , : @ # ( )" "$(ns_ids_scroll_top)"
back_to_pad
check "配置回到出厂列表" "$NS_DEFAULTS" "$(ns_cfg)"

section "[67] 键盘左列：惯性滑到底露出「自定义」，点开直达设置页"
ns_numpad
check "滑动前「自定义」在列外" "no" "$(ns_side | grep -qw 自定义 && echo yes || echo no)"
# 一下快滑只拖了两行多：不靠惯性滑行到不了底
ns_x="$(awk -v W="$W" 'BEGIN{ printf "%d", W / 6.2 / 2 }')"
ns_y0="$(awk -v top="$KBTOP" -v rp="$ROWPX" 'BEGIN{ printf "%d", top + rp * 2.6 }')"
ns_y1="$(awk -v top="$KBTOP" -v rp="$ROWPX" 'BEGIN{ printf "%d", top + rp * 0.4 }')"
swipe_xy "$ns_x" "$ns_y0" "$ns_x" "$ns_y1" 40000 2
check "惯性滑到底：最底下是「自定义」" "自定义" "$(ns_side | awk '{print $NF}')"
check "滑动不上屏" "" "$(get_pad_text)"
hd "hilog -r" >/dev/null
kb_tap_node 自定义
sleep 2
check "点「自定义」直达数字键盘符号页" "yes" "$(hd 'hilog -x -T WindApp' | grep -q 'onNewWant settings_page=keyboard' && echo yes || echo no)"
reset_pad

section "[76] 关于：隐私政策页可打开，写明不联网与数据删除方式"
settings_start about
ui_tap text 隐私政策; sleep 1.2
check "隐私政策页：不联网" "yes" "$(ui_has textc 不联网)"
check "隐私政策页：网络权限可随时收回" "yes" "$(ui_has textc 网络权限可以在系统设置里随时收回)"

section "[76a] 隐私同意：撤回后回到提示页，可看全文；不同意即退出、再开仍提示，同意后进首页"
settings_start about
ui_tap text 隐私政策; sleep 1.2
for _ in 1 2 3 4 5 6 7 8; do ui_scroll; done
ui_tap text 撤回同意; ui_tap text 取消; sleep 0.5
check "取消撤回：仍在隐私政策页" "yes" "$(ui_has text 撤回同意)"
ui_tap text 撤回同意; sleep 1
ui_dump; revoke_xy="$(python3 -I -c '
import sys, json
t = open(sys.argv[1], encoding="utf-8").read(); d = json.loads(t[t.index("{"):]); best = None
def walk(n):
    global best
    a = n.get("attributes", {})
    if a.get("text") == "撤回同意": best = a["bounds"]  # 对话框的确认键排在最后
    for c in n.get("children", []): walk(c)
walk(d)
import re
x1, y1, x2, y2 = map(int, re.findall(r"\d+", best or "[0,0][0,0]"))
print((x1 + x2) // 2, (y1 + y2) // 2)' "$UIF")"
tap_xy ${revoke_xy} 3; flush
check "撤回后回到提示页" "yes" "$(ui_has text 欢迎使用清风输入法)"
check "有「不同意并退出」" "yes" "$(ui_has text 不同意并退出)"
ui_tap id consent-policy; sleep 1
check "可点开全文" "yes" "$(ui_has text 联网)"
hd "uitest uiInput keyEvent Back" >/dev/null; sleep 1
ui_tap text 不同意并退出; sleep 2
check "不同意：应用退出" "no" "$(ui_dump; ui_has_now text 欢迎使用清风输入法)"
settings_start
check "再开仍提示" "yes" "$(ui_has text 欢迎使用清风输入法)"
check "没同意前不显示首页" "no" "$(ui_has_now text 开始使用)"
ui_tap text 同意; sleep 2
check "同意后进首页" "yes" "$(ui_has text 开始使用)"
settings_start
check "同意过不再提示" "yes" "$(ui_has text 开始使用)"
back_to_pad

section "[77] 关于：分享诊断信息弹出系统分享面板"
settings_start about
ui_tap text 诊断信息; sleep 2
snapshot_diag="$(ui_dump; ui_all_texts | tr '\n' '|')"
echo "  ${D_}诊断页：${snapshot_diag:0:200}${N}"
ui_tap text 诊断包; sleep 4
ui_dump
[[ -n "${SHOT_DEBUG:-}" ]] && { cp "$UIF" /tmp/claude-1000/w/s77.json; "$HDC" shot /tmp/claude-1000/w/s77.jpeg; }
# 鸿蒙的「诊断包」是导出成 zip：弹的是系统文件选择器（保存位置 Download / Documents），不是分享面板——断言改成这个
check "弹出了系统文件选择器（导出诊断包；鸿蒙没有安卓那样的分享面板）" "yes" "$( (ui_all_texts | grep -qxE 'Download|Documents') && echo yes || echo no)"
dev "uitest uiInput keyEvent Back"; dsleep 1; flush
sleep 1

section "[78] 高级：恢复键盘设置清掉 ui.android.*（弹框确认），词库与输入设置不动"
back_to_pad
kb_cmd "kb:haptic=false"
check "前置：写进了 haptic = false" "yes" "$(read_file mobile/keyboard.toml | grep -q '^haptic = false' && echo yes || echo no)"
settings_start advanced
ui_tap text 恢复键盘设置; sleep 1
ui_tap text 恢复; sleep 2
back_to_pad
kb_after="$(read_file mobile/keyboard.toml)"
check "恢复后 haptic / candidate_comment 都清掉了" "no no" "$(grep -q '^haptic' <<< "$kb_after" && echo yes || echo no) $(grep -q '^candidate_comment' <<< "$kb_after" && echo yes || echo no)"
kb_cmd "kbreset"
reset_pad
