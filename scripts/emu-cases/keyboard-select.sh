# 键盘选择面板 / 快捷面板 / 「123」默认进九宫（对应安卓 emu-cases/keyboard-select.sh）。
# 安卓按无障碍节点（文字 / 描述）点面板格子；鸿蒙面板是 ArkUI 组件，格子标签是 Text 节点，
# uitest dumpLayout 读得到（当前方案那格靠底色区分——accessibilityText 的「·当前」dump 里不出）。

ks_open() { tb_tap 1; sleep 0.8; }                  # 工具栏常驻第 1 项「键盘」（第 0 项是快捷面板入口）
KS_LABELS=("全键盘拼音" "九宫格拼音" "双拼键盘" "五笔键盘" "五笔拼音键盘" "清风英文" "英文直输" "键盘管理")
ks_current() {   # 面板里当前高亮的那格标签：底色与多数格不同的那个
    ui_dump
    local l bg out="" common
    declare -A seen
    for l in "${KS_LABELS[@]}"; do bg="$(ui_bg "$l")"; seen[$l]="$bg"; out+="$bg"$'\n'; done
    common="$(printf '%s' "$out" | sort | uniq -c | sort -rn | head -1 | awk '{print $2}')"
    for l in "${KS_LABELS[@]}"; do
        [[ -n "${seen[$l]}" && "${seen[$l]}" != "$common" ]] && { echo "$l"; return; }
    done
}
ks_back() { panel_back; sleep 0.6; }

section "[69] 键盘选择：工具栏出厂常驻「键盘」排第一，打开后列出方案、清风英文、英文直输、键盘管理，五笔高亮"
kb_cmd "kbreset"
reset_pad; settle_bar
ks_open
ui_dump
check "第一个常驻项打开的是键盘选择" "yes" "$(ui_has_now text 键盘选择)"
ks_has() { ui_has_now text "$1"; }
check "各格" "yes yes yes yes yes" "$(ks_has 全键盘拼音) $(ks_has 清风英文) $(ks_has 英文直输) $(ks_has 键盘管理) $(ks_has 五笔键盘)"
check "不再有「数字九宫」「英文键盘」格" "no no" "$(ks_has 数字九宫) $(ks_has 英文键盘)"
check "当前方案（五笔）高亮" "五笔键盘" "$(ks_current)"
ks_back

section "[70] 键盘选择：点「全键盘拼音」切到拼音并回到键盘，再点「五笔键盘」切回"
reset_pad; settle_bar
ks_open
ui_tap text 全键盘拼音
sleep 6
reset_pad
tap_keys n i SPACE
check_match "切到拼音：ni 出汉字" "$CN" "$(get_pad_text)"
reset_pad; settle_bar     # 上屏后条区是联想候选，收一下才露出工具栏
ks_open
check "再打开：全键盘拼音高亮" "全键盘拼音" "$(ks_current)"
ui_tap text 五笔键盘
sleep 6
check_match "切回五笔：aa 出汉字" "$CN" "$(wait_chinese)"

section "[71] 键盘选择：点「英文直输」字母直出、无候选，切回五笔"
reset_pad; settle_bar
ks_open
ui_tap text 英文直输
sleep 2
reset_pad
tap_keys b e a u
check "英文直输：字母逐个直接上屏" "beau" "$(get_pad_text)"
reset_pad; settle_bar
ks_open
check "英文直输高亮" "英文直输" "$(ks_current)"
ui_tap text 五笔键盘
sleep 6
check_match "切回五笔：aa 出汉字" "$CN" "$(wait_chinese)"

section "[72] 键盘选择：点「清风英文」进英文方案出补全候选，中英键切回五笔"
reset_pad; settle_bar
ks_open
ui_tap text 清风英文
sleep 4
reset_pad
tap_keys b e a u
check "清风英文：字母进组合，输入框暂空" "" "$(get_pad_text)"
sleep 0.5
# 首项是原文 beau，点第二个候选（补全词）
cs=(); while IFS= read -r l; do [[ -n "$l" ]] && cs+=("$l"); done < <(cand_texts)
[[ -n "${cs[1]:-}" ]] && tap_cand_text "${cs[1]}" || tap_xy $(( W / 2 )) "$BARY" 0.6
check_match "清风英文：点补全词上屏" '^[Bb]eau[a-z]+ $' "$(get_pad_text)"
reset_pad; settle_bar
ks_open
check "清风英文高亮" "清风英文" "$(ks_current)"
ks_back
# 面板切进英文方案时记下了切走前的中文方案：中英键原路回五笔
reset_pad
tap_key LANG; sleep 4
check_match "中英键切回五笔：aa 出汉字" "$CN" "$(wait_chinese)"

section "[73] 键盘选择：「键盘管理」打开设置的方案页"
# 宿主页就是设置 App 的进程（EntryAbility 已载入 InputDev，onNewWant 不换页）：看输入法发出的直达请求日志
reset_pad; settle_bar
hd "hilog -r" >/dev/null
ks_open
[[ -n "${SHOT_DEBUG:-}" ]] && { ui_dump; cp "$UIF" /tmp/claude-1000/w/s73.json; }
ui_tap text 键盘管理
sleep 2
check "输入法拉起设置并直达方案页" "yes" "$(hd 'hilog -x -T WindApp' | grep -q 'onNewWant settings_page=schema' && echo yes || echo no)"
reset_pad

section "[74] 快捷面板：顶上不再有方案行，「键盘」格打开键盘选择，「设置」在最后一格"
reset_pad; settle_bar
tb_tap 0; sleep 0.8
ui_dump
check "没有方案分段" "no" "$( [[ "$(ui_has_now text 全拼)$(ui_has_now text 五笔)$(ui_has_now text 双拼)" == *yes* ]] && echo yes || echo no)"
# 「设置」排在「单手」之后：下一行，或同一行更靠右
read -r sx sy _ <<< "$(ui_find text 设置)"
read -r hx hy _ <<< "$(ui_find text 单手)"
check "「设置」在「单手」之后" "yes" "$( [[ -n "$sy" && -n "$hy" ]] && (( sy > hy + 10 || (sy >= hy - 10 && sy <= hy + 10 && sx > hx) )) && echo yes || echo no)"
ui_tap text 键盘; sleep 0.8
check "快捷面板「键盘」格打开键盘选择" "yes" "$(ui_has text 键盘选择)"
ks_back
reset_pad

section "[75] 「123」默认先进九宫数字（不设 number_page 时）"
kb_cmd "kbdrop:number_page"
reset_pad
tap_key SYM; sleep 0.8
ui_dump
check "123 → 九宫数字层（左列符号露出来）" "yes" "$(ui_has_now text '左列·+')"
tap_cell 3 "$NUM_W" 1   # 底行「返回」回字母层
kb_cmd "kbreset"
reset_pad
