# 光标联想（被 emu-test.sh source）。断言同安卓 scripts/emu-cases/cursor-assoc.sh 的 [98] [99]；
# 鸿蒙的 [99] 已是键盘内提示，这里编成 [98] [98b]。
#
# 改字时把光标挪到正文中间，按光标前的词出联想（mobile.association.cursor，默认开）：
# 光标在词边界出、在词中间不出；与光标后正文开头重复的候选滤掉；点联想插在光标处。
# 判据用五笔：trwu = 我们、wygd = 今天。

ca_key() {   # 物理方向键：左 2014、右 2015；无编码时输入法不拦，光标在宿主里动
    local i
    for (( i = 0; i < $2; i++ )); do dev "uitest uiInput keyEvent $1"; done
    flush; sleep 0.8
}
ca_list() { cand_texts | tr '，' '\n' | sed '/^$/d'; }

section "[98] 光标联想：挪到「我们|今天」出联想且不重复光标后的「今」；挪进词中间不出"
reset_pad
tap_keys t r w u SPACE w y g d SPACE
check "打出「我们今天」" "我们今天" "$(get_pad_text)"
ca_key 2014 2
c1="$(ca_list)"
echo "    光标在「我们|今天」：$(echo "$c1" | tr '\n' ' ')"
check "词边界出联想" "yes" "$([[ -n "$c1" ]] && echo yes || echo no)"
check "不出与光标后重复的「今」「今天」" "no" "$(echo "$c1" | grep -qxE '今|今天' && echo yes || echo no)"
ca_key 2014 1
c2="$(ca_list)"
echo "    光标在「我|们今天」：$(echo "$c2" | tr '\n' ' ')"
check "词中间不出联想" "" "$c2"

section "[98b] 光标联想：点联想插在光标处，光标后正文不动"
reset_pad
tap_keys t r w u SPACE w y g d SPACE
ca_key 2014 2
pick="$(ca_list | head -1)"
[[ -n "$pick" ]] || die "[98b] 词边界没出联想"
tap_cand_text "$pick" || die "[98b] 读不到联想的位置"
check "插在光标处" "我们${pick}今天" "$(get_pad_text)"
reset_pad
