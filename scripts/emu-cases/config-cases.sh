# 需要改核心 / 键盘配置的分组（对应安卓 emu-test.sh 里 [35][40][49]–[53] 与 emu-cases/keymap-gestures.sh [95]–[97]）。
# 配置经 InputDev 的命令通道（run_cmd / kb_cmd，见 docs/e2e.md）写进输入法沙箱：
#   cfg:<点分键>=<值> 核心配置（写完发 ReloadConfig，即时生效）；kb:<键>=<值> mobile/keyboard.toml（弹键盘时重读）；
#   f64:mobile/keymap.toml=<base64> 键位文件。每组结束把用到的配置写回出厂值。
km_swipe() {   # key dy_rows：从键中心竖滑 dy_rows 行（负 = 上滑），等抬手出字
    local kx="${KX[$1]}" ky="${KY[$1]}"
    swipe_xy "$kx" "$ky" "$kx" $(( ky + ROWPX * $2 / 2 )) 1200 0.8
}

section "[35] 简入繁出：开启后「我们」上屏为「我們」"
run_cmd "cfg:input.s2t.enabled=true" 40
tap_field "$PAD"; dsleep 1
reset_pad
tap_keys t r w u SPACE
check "简入繁出上屏繁体" "我們" "$(get_pad_text)"
run_cmd "cfg:input.s2t.enabled=false" 40
tap_field "$PAD"; dsleep 1
reset_pad

section "[40] 开着「编码也显示在输入框里」：上屏后输入框不留占位符"
kb_cmd "kb:inline_preedit=true"
reset_pad
tap_keys a a
check "内联编码写进输入框" "aa" "$(get_pad_text)"
tap_key SPACE
check "上屏后不留占位空格" "式" "$(get_pad_text)"
reset_pad
tap_key a; tap_key BS
check "内联编码退格清空后不留残码" "" "$(get_pad_text)"
kb_cmd "kbreset"
reset_pad

section "[49] 智能联想：前缀词只显示补出的一截、出下一词；可开「空格选首个联想」"
reset_pad
tap_key q; tap_key SPACE
sleep 0.6
assoc_nodes="$(cand_texts)"
check "候选条上没有以「我」开头的整词" "no" "$(grep -q '^我' <<< "$assoc_nodes" && echo yes || echo no)"
check "前缀词「我们」只显示「们」" "yes" "$(grep -qE '^们(，|$)' <<< "$assoc_nodes" && echo yes || echo no)"
check "联想里有下一词「的」" "yes" "$(grep -qE '^的(，|$)' <<< "$assoc_nodes" && echo yes || echo no)"
# 打开 mobile.association.space_commits：联想态空格上屏首个联想，而不是出空格
run_cmd "cfg:mobile.association.space_commits=true" 40
tap_field "$PAD"; dsleep 1
reset_pad
tap_keys a a SPACE; sleep 0.5
tap_key SPACE
check_match "开启后联想态空格选首个联想" '^式[^ ]+$' "$(get_pad_text)"
run_cmd "cfg:mobile.association.space_commits=false" 40
tap_field "$PAD"; dsleep 1
reset_pad

section "[50] 联想看光标前文：逐字上屏「今」「天」，下一词按「今天」接"
reset_pad
for w in w y n b; do tap_key "$w"; done
sleep 0.4
# 四码唯一可能已自动上屏；没上屏再按空格（联想态空格是出空格，不能无条件按）
[[ "$(get_pad_text)" == "今" ]] || tap_key SPACE
for w in g d i SPACE; do tap_key "$w"; done
sleep 0.6
check "逐字上屏「今」「天」" "今天" "$(get_pad_text)"
assoc_nodes="$(cand_texts)"
check "下一词按「今天」接（有「早上」）" "yes" "$(grep -qE '^早上(，|$)' <<< "$assoc_nodes" && echo yes || echo no)"
reset_pad

section "[51] 英文标签改成 A：中英键、英文补空格、联想态回车照常（判据是引擎的 latin_input，不是标签文字）"
# 以前宿主拿短称 == "英" 判断英文模式，用户把 [ui.labels] english 改成别的字就全线失效
run_cmd "cfgs:ui.labels.english=$(b64 A)" 40
tap_field "$PAD"; dsleep 1
[[ -n "$(wait_chinese)" ]] || echo "  ${D_}改标签后中文未就绪${N}"
reset_pad
tap_key LANG; sleep 4
tap_keys h i SPACE
check "标签为 A 时英文空格上屏原文 + 自动空格" "hi " "$(get_pad_text)"
tap_key PERIOD
check "标签为 A 时英文句点吃掉自动空格" "hi. " "$(get_pad_text)"
tap_key LANG; sleep 3
check_match "标签为 A 时切回中文出汉字" "$CN" "$(wait_chinese)"
# 联想态回车：直接换行，不被联想拦住
reset_pad
tap_keys a a SPACE; sleep 0.5
tap_key ENTER
tap_keys a a SPACE; sleep 0.5
check "标签为 A 时联想态回车换行" $'式\n式' "$(get_pad_text)"
run_cmd "cfgs:ui.labels.english=$(b64 英)" 40
tap_field "$PAD"; dsleep 1
reset_pad

section "[52] 按键语义归核心：关自动空格、挪光标后句点、物理键数字选词、联想态上滑数字"
# 1. 关闭自动空格：空格只上屏原文，句点不换位
kb_cmd "kb:auto_space=false"
reset_pad
tap_key LANG; sleep 4
tap_keys h i SPACE
check "关自动空格：空格只上屏原文" "hi" "$(get_pad_text)"
tap_key PERIOD
check "关自动空格：句点不换位" "hi." "$(get_pad_text)"
tap_key LANG; sleep 3
[[ -n "$(wait_chinese)" ]] || echo "  ${D_}切不回中文${N}"
kb_cmd "kbreset"
# 2. 补空格之后光标被挪走：句点不能再把「光标前一格」换掉
reset_pad
tap_key LANG; sleep 4
tap_keys h i SPACE
check "补空格后" "hi " "$(get_pad_text)"
key_event $PHY_LEFT
tap_key PERIOD
check "挪光标后句点：原地插入，不吃字母" "hi. " "$(get_pad_text)"
tap_key LANG; sleep 3
[[ -n "$(wait_chinese)" ]] || echo "  ${D_}切不回中文${N}"
# 3. 物理键盘数字照电脑习惯选候选（软键盘数字不选，见 [45]）；KEY_1 = 2001
reset_pad
key_event $PHY_A; key_event $PHY_A; key_event 2001
check "物理键 aa + 1 选首个候选" "式" "$(wait_pad_match '^式$')"
# 4. 联想态（空格后候选条是联想）软键盘上滑出数字：先收起联想，数字原样上屏
reset_pad
tap_keys a a SPACE; sleep 0.5
swipe_sym q
check_match "联想态上滑数字：数字原样上屏" '^[\x{4e00}-\x{9fa5}]1$' "$(get_pad_text)"
reset_pad

section "[53] 英文组码时点符号页符号、九宫格数字：选词后不多补空格（commitDirect 不补）"
reset_pad
tap_key LANG; sleep 4
tap_keys h e l
full123; tap_cell 3 "${SYM_W[3]}" 0; sleep 0.8
sym_cell 0 0
check_match "英文组码点符号：词后紧跟符号，无空格" '^[A-Za-z]+[^ A-Za-z]$' "$(get_pad_text)"
tap_xy "$SYM_BACK_X" "$SYM_BOTTOM_Y" 0.6
leave123
reset_pad
tap_keys h e l
tap_key SYM; tap_cell 2 "${SYM_W[2]}" 0
tap_cell 0 "$NUM_W" 1
check_match "英文组码点九宫格数字：词后紧跟数字，无空格" '^[A-Za-z]+1$' "$(get_pad_text)"
tap_cell 3 "$NUM_W" 1; tap_cell 3 "${SYM_W[3]}" 1
tap_key LANG; sleep 3
[[ -n "$(wait_chinese)" ]] || echo "  ${D_}[53] 切不回中文${N}"
reset_pad

section "[95] 键位覆盖：z 上滑《、c 下滑——、x 下滑全选"
KM_TOML=$'version = 1\n[layer.letters.key.z]\nswipe_up = { text = "《" }\n[layer.letters.key.c]\nswipe_down = { text = "——" }\n[layer.letters.key.x]\nswipe_down = { func = "select_all" }\n'
run_cmd "f64:mobile/keymap.toml=$(b64 "$KM_TOML")" 40
restart_pad
reset_pad
[[ -n "$(wait_chinese)" ]] || echo "  ${D_}中文方案未就绪${N}"
reset_pad
km_swipe z -3
check "z 上滑：出《" "《" "$(get_pad_text)"
km_swipe c 3
check "c 下滑：接上——" "《——" "$(get_pad_text)"
km_swipe x 3
tap_key BS
check "x 下滑全选，再退格：整个输入框清空" "" "$(get_pad_text)"
run_cmd "fdel:mobile/keymap.toml" 40
restart_pad
reset_pad

section "[96] 键位覆盖：z 上滑模板 {date}"
KM_TOML=$'version = 1\n[layer.letters.key.z]\nswipe_up = { template = "{date}" }\n'
run_cmd "f64:mobile/keymap.toml=$(b64 "$KM_TOML")" 40
restart_pad
reset_pad
[[ -n "$(wait_chinese)" ]] || echo "  ${D_}中文方案未就绪${N}"
reset_pad
km_swipe z -3
check "z 上滑：上屏设备当天日期" "$(hd 'date +%Y-%m-%d')" "$(get_pad_text)"
run_cmd "fdel:mobile/keymap.toml" 40
restart_pad
reset_pad

section "[97] 有编码时空格上滑选第二候选、中英键上滑选第三候选"
kb_cmd "kb:second_candidate_swipe=true,kb:third_candidate_swipe=true"
[[ -n "$(wait_chinese)" ]] || echo "  ${D_}开候选上滑后起不来中文${N}"
reset_pad
tap_keys a a SPACE
r7_first="$(get_pad_text)"
reset_pad
tap_keys a a; km_swipe SPACE -3
r7_second="$(get_pad_text)"
reset_pad
tap_keys a a; km_swipe LANG -3
r7_third="$(get_pad_text)"
check_match "空格上滑上屏一个汉字候选" '^[\x{4e00}-\x{9fa5}]+$' "$r7_second"
check_match "中英键上滑上屏一个汉字候选" '^[\x{4e00}-\x{9fa5}]+$' "$r7_third"
check "三者互不相同（首选 / 第二 / 第三）" "yes" \
    "$([[ "$r7_first" != "$r7_second" && "$r7_first" != "$r7_third" && "$r7_second" != "$r7_third" ]] && echo yes || echo "no: $r7_first $r7_second $r7_third")"
reset_pad
km_swipe SPACE -3
check "没有编码时空格上滑什么也不出" "" "$(get_pad_text)"
kb_cmd "kbreset"
reset_pad
