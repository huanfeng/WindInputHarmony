# 单个方案设置（方案设置页）的 e2e 用例（对应安卓 emu-cases/schema-settings.sh [58]–[61]）。
#
# 入口：设置 → 方案 → 方案列表某行的齿轮（id「schemeGear:方案名」）→ 分组子页。设置 App 是 ArkUI 原生控件，
# 按文字 / id 在 dumpLayout 里找。判据看两处：覆盖文件 user/schema_overrides/<id>.toml 写了什么（经 RPC 读输入法沙箱），
# 以及打字时真的变了。用例前后把五笔的覆盖文件备份 / 还原，不碰别的用例留下的扩展词库开关。

SS_OV_PATH="user/schema_overrides/wubi86.toml"
ss_ov() { read_file "$1"; }
ss_open_detail() {   # 方案显示名：设置 → 方案 → 齿轮（第一屏：分组入口）
    settings_start schema
    ui_tap id "schemeGear:$1" || die "找不到「$1」的齿轮"
    sleep 1.5
}
ss_open_group() { ui_tap_scroll text "$1" 8 || die "方案设置页找不到分组「$1」"; sleep 1.2; }
ss_tap_row() { ui_tap_scroll text "$1" 8 || die "详情页找不到「$1」"; sleep 1.2; }
ss_type_wubi() {   # 在五笔下打一串码，返回输入框内容（不按空格）
    local k
    for k in $(grep -o . <<< "$1"); do tap_key "$k"; done
    sleep 0.6
    get_pad_text
}
ss_init() {      # 备份五笔覆盖文件并删掉（每组开头）；在宿主页里调
    SS_OV_WUBI="$(ss_ov "$SS_OV_PATH" 2>/dev/null)"
    run_cmd "fdel:$SS_OV_PATH" 40
}
ss_restore() {   # 每组结尾：回宿主页，把备份写回去
    back_to_pad
    if [[ -n "$SS_OV_WUBI" ]]; then
        run_cmd "f64:$SS_OV_PATH=$(b64 "$SS_OV_WUBI")" 40
    else
        run_cmd "fdel:$SS_OV_PATH" 40
    fi
    reset_pad
}

section "[58] 方案设置页：方案列表每行有齿轮，分组按方案类型列出，返回回到列表"
ss_init
ss_open_detail 五笔
ui_dump
check "信息头：类型 · 来源 · 版本" "yes" "$(ui_has_now textc '码表 · 应用自带 · 版本')"
check "码表方案有「上屏」组" "yes" "$(ui_has_now text 上屏)"
ui_scroll; ui_scroll; ui_dump
check "码表方案有「整句输入（实验性）」组" "yes" "$(ui_has_now text 整句输入（实验性）)"
ui_scroll; ui_scroll; ui_scroll
ss_open_group 调频
ui_dump
check "调频组列出全部参数（不折叠）" "yes" "$(ui_has_now text 调频策略)"
check "标题栏有「恢复默认」" "yes" "$(ui_has_now text 恢复默认)"
check "行内不标「已自定义」" "no" "$(ui_has_now textc 已自定义)"
ui_back; ui_back
check "返回回到方案列表" "yes" "$(ui_has text 所有拼音方案共用)"
ui_tap id "schemeGear:清风英文"; sleep 1.5
ui_dump
check "英文方案没有整句输入" "no" "$(ui_has_now text 整句输入（实验性）)"
ss_open_group 自定义行为
check "英文方案：标点显示方案自带的英文标点" "yes" "$(ui_has text 英文标点)"
check "手机上不列候选横竖排" "no" "$(ui_has_now text 候选排列)"
ss_restore

section "[59] 方案设置页：五笔改成英文标点，切走再切回后逗号出半角；选回「跟随全局」后恢复"
ss_init
ss_open_detail 五笔
ss_open_group 自定义行为
ss_tap_row 标点
ui_tap text 英文标点; sleep 1.2
ui_dump
check "改了也不在行里加「已自定义」（行高不变）" "no" "$(ui_has_now textc 已自定义)"
back_to_pad
check "覆盖文件写了 [punct] mode = english" "yes" "$(ss_ov "$SS_OV_PATH" | grep -q '^mode = "english"' && echo yes || echo no)"
reset_pad
# 标点态是方案代际同步的：改的是当前方案时，本代际内用户手动切的标点态胜出，切一次才生效
lang_menu_pick 全拼; sleep 7
lang_menu_pick 五笔; sleep 3
reset_pad
tap_key COMMA
check "五笔下逗号出半角" "," "$(get_pad_text)"
ss_open_detail 五笔
ss_open_group 自定义行为
ss_tap_row 标点
ui_tap text 跟随全局; sleep 1.2
back_to_pad
check "选回默认值即删掉覆盖" "no" "$(ss_ov "$SS_OV_PATH" | grep -q 'punct' && echo yes || echo no)"
reset_pad
lang_menu_pick 全拼; sleep 7
lang_menu_pick 五笔; sleep 3
reset_pad
tap_key COMMA
check "恢复后逗号出全角" "，" "$(get_pad_text)"
ss_restore

section "[60] 方案设置页：五笔改「全码唯一自动上屏」，打 wynb 立即生效；拨回默认后恢复"
ss_init
ss_open_detail 五笔
ss_open_group 上屏
ss_tap_row 全码唯一自动上屏
back_to_pad
ov="$(ss_ov "$SS_OV_PATH")"
if grep -q '^auto_commit_at_full = true' <<< "$ov"; then ac_on=yes
elif grep -q '^auto_commit_at_full = false' <<< "$ov"; then ac_on=no
else ac_on=""; fi
check "覆盖文件写了 [engine.codetable] auto_commit_at_full" "yes" "$([[ -n "$ac_on" ]] && echo yes || echo no)"
reset_pad
got="$(ss_type_wubi wynb)"
check "覆盖后（自动上屏=$ac_on）：wynb 不按空格" "$([[ $ac_on == yes ]] && echo 今)" "$got"
[[ -n "$got" ]] || tap_key SPACE
ss_open_detail 五笔
ss_open_group 上屏
ss_tap_row 全码唯一自动上屏
back_to_pad
check "拨回默认值即删掉覆盖" "no" "$(ss_ov "$SS_OV_PATH" | grep -q 'auto_commit_at_full' && echo yes || echo no)"
reset_pad
got="$(ss_type_wubi wynb)"
check "恢复后行为翻回来：wynb 不按空格" "$([[ $ac_on == yes ]] || echo 今)" "$got"
[[ -n "$got" ]] || tap_key SPACE
reset_pad
ss_restore

section "[61] 方案设置页：标题栏恢复默认——分组页只清本组，第一屏清整个方案，扩展词库开关不受影响"
ss_init
ss_open_detail 五笔
ss_open_group 扩展词库
# 扩展词库开关：与方案设置写同一个覆盖文件。点第一个开关行（行政区域）
ss_tap_row 行政区域
ui_back
ss_open_group 自定义行为
ss_tap_row 标点
ui_tap text 英文标点; sleep 1.2
ui_back
ss_open_group 整句输入（实验性）
ss_tap_row 启用整句输入
ui_back
back_to_pad
ov="$(ss_ov "$SS_OV_PATH")"
check "三项都写进了覆盖文件" "yes yes yes" "$(grep -q 'dictionaries' <<< "$ov" && echo yes || echo no) $(grep -q 'mode = "english"' <<< "$ov" && echo yes || echo no) $(grep -q 'sentence_input = true' <<< "$ov" && echo yes || echo no)"
ss_open_detail 五笔
ss_open_group 自定义行为
ui_tap text 恢复默认; sleep 1
check "分组页恢复先确认，写明本组" "yes" "$(ui_has textc '「自定义行为」里改过的 1 项')"
ui_tap text 恢复; sleep 1.5
ui_tap text 恢复默认; sleep 1
check "本组已无改动时直接提示、不弹确认" "no" "$(ui_has_now text 恢复)"
back_to_pad
ov="$(ss_ov "$SS_OV_PATH")"
check "分组恢复：本组的标点清掉，别组的整句开关仍在" "no yes" "$(grep -q 'punct' <<< "$ov" && echo yes || echo no) $(grep -q 'sentence_input = true' <<< "$ov" && echo yes || echo no)"
ss_open_detail 五笔
ui_tap text 恢复默认; sleep 1
check "第一屏恢复先确认，写明整个方案" "yes" "$(ui_has textc '本方案改过的 1 项设置')"
ui_tap text 恢复; sleep 1.5
check "第一屏不再有「全部恢复默认」行" "no" "$(ui_has_now text 全部恢复默认)"
back_to_pad
ov="$(ss_ov "$SS_OV_PATH")"
check "全部恢复后整句开关清掉、扩展词库开关仍在" "no yes" "$(grep -q 'sentence_input' <<< "$ov" && echo yes || echo no) $(grep -q 'dictionaries' <<< "$ov" && echo yes || echo no)"
ss_restore
