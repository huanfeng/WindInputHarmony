# 方案包导入的 e2e 用例（对应安卓 emu-cases/schema-import.sh [53b]–[57]）。
#
# 入口：设置 → 方案 → 高级 → 导入方案 → 系统文件选择器（DocumentViewPicker，是另一个应用的窗口，但 dumpLayout 读得到）。
# 安卓走文件关联（SchemeImportActivity 的 VIEW intent）绕过选择器；鸿蒙没有对应的文件关联入口，只有设置页入口，
# 所以包要放到选择器看得到的位置：本机生成 → scp 到 Windows 机 → hdc file send 到 /storage/media/100/local/files/Docs/Download/，
# 选择器里「浏览 → 我的手机 → Download」点文件名即选中（单选，不用再点「完成」）。
# 导入流程本身（预览 / 确认 / 结果 / 删除 / 恢复）是设置 App 里的对话框，按文字点。

SI_USER_SCHEMAS="user/schemas"
si_user_file_exists() { [[ -n "$(read_file "$SI_USER_SCHEMAS/$1")" ]] && echo yes || echo no; }
si_has_text() { ui_has text "$1"; }
si_open_import() {   # 设置 → 方案 → 高级 → 导入方案，选中 Download 里的 $1，等预览出来
    settings_start schema
    ui_tap_scroll text 高级 6; sleep 1.2
    ui_tap text 导入方案; sleep 3
    ui_tap_once text 知道了                     # 首次打开选择器的说明框
    ui_tap_once text 浏览; sleep 1.5
    ui_tap_once text 我的手机; sleep 1.5
    ui_tap_once text Download; sleep 1.5
    ui_tap text "$1"
    sleep 8
}
si_wait_text() {   # 等界面出现某段文字（导入要现编词库，慢），最多 $2 秒（默认 300：导入要现编词库，模拟器上 98 五笔约 130 秒）→ yes / no
    local i n="${2:-300}"
    for ((i = 0; i < n; i += 3)); do
        ui_dump
        [[ -n "$(ui_find text "$1")" ]] && { echo yes; return; }
        sleep 2
    done
    cp "$UIF" /tmp/claude-1000/w/si-fail.json 2>/dev/null; "$HDC" shot /tmp/claude-1000/w/si-fail.jpeg 2>/dev/null
    echo no
}
si_gear() {   # 方案显示名：设置 → 方案 → 齿轮 → 翻到最下方（露出「删除方案 / 恢复自带版本」）
    settings_start schema
    ui_tap id "schemeGear:$1" || echo "  ${R}找不到「$1」的设置入口${N}"
    sleep 1.5
    ui_scroll; ui_scroll; ui_scroll; ui_scroll
    ui_dump
}
si_clean() {   # 上次中途断掉可能留下的导入残留（用户层同名方案 / 词库副本）：每组开头先清（在宿主页里调）
    run_cmd "fdel:user/schemas/wubi98.schema.toml,fdel:user/schemas/wubi98_pinyin.schema.toml,fdel:user/schemas/wubi98,fdel:user/schemas/wubi86_pinyin.schema.toml,fdel:user/schemas/pinyin.schema.toml,fdel:user/schemas/pinyin,fdel:user/schemas/mymix.schema.toml" 60
}
si_build_pkgs() {
    SI_TMP="$(mktemp -d)"
    python3 -I - "$ROOT/entry/src/main/resources/rawfile/data/schemas" "$SI_TMP" "$ROOT/../WindInputCodeTable/schemas/wubi98" <<'PY'
import sys, zipfile
src, tmp, src98 = sys.argv[1], sys.argv[2], sys.argv[3]
def pkg(out, files, title=None):
    with zipfile.ZipFile(f"{tmp}/{out}", "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("package.toml", '[package]\nformat_version = 2\n' + (f'title = "{title}"\n' if title else ''))
        for rel, data in files:
            z.writestr(rel, data)
t = open(f"{src}/wubi86_pinyin.schema.toml", encoding="utf-8").read()
assert 'name = "五笔拼音"' in t
pkg("override.wpkg", [("wubi86_pinyin.schema.toml", t.replace('name = "五笔拼音"', 'name = "覆盖版五笔拼音"', 1))])
p = open(f"{src}/pinyin.schema.toml", encoding="utf-8").read()
assert 'name = "全拼"' in p
d = open(f"{src}/pinyin/rime_frost.dict.yaml", "rb").read()
pkg("override2.wpkg", [("pinyin.schema.toml", p.replace('name = "全拼"', 'name = "新全拼"', 1)), ("pinyin/rime_frost.dict.yaml", d)])
mix = '[schema]\nid = "mymix"\nname = "我的混输"\n\n[engine]\ntype = "mixed"\n\n[engine.mixed]\nprimary_schema = "pinyin"\nsecondary_schema = "pinyin"\n'
pkg("mymix.wpkg", [("mymix.schema.toml", mix)])
with zipfile.ZipFile(f"{tmp}/notpkg.zip", "w") as z:
    z.writestr("readme.txt", "not a scheme package")
with zipfile.ZipFile(f"{tmp}/wubi98.wpkg", "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("package.toml", '[package]\nformat_version = 2\ntitle = "98五笔"\ndescription = "社区 98 五笔"\n')
    for rel in ("wubi98.schema.toml", "wubi98_pinyin.schema.toml", "wubi98/wubi98_cidian.dict.yaml"):
        z.write(f"{src98}/{rel}", rel)
PY
}

skip_section "[53b] 文件关联的 intent-filter 匹配：.wpkg / zip 的 VIEW 与 SEND 都能解析到导入 Activity" "平台差异：鸿蒙没有方案包的文件关联入口——module.json5 的 skills 只声明了桌面入口与 com.windinput.ime scheme（授权回跳），没有 .wpkg / zip 的 viewData；导入只走设置页的文件选择器（SchemeImportUi.ets 文件头），选择器入口由 [54]–[57] 覆盖"

section "[54] 导入方案：98 五笔（文件选择器入口）预览 → 导入 → 可启用 → 删除"
si_build_pkgs
si_clean
push_doc "$SI_TMP/wubi98.wpkg" || die "推送 wubi98.wpkg 失败"
si_open_import wubi98.wpkg
check "预览：标题" "yes" "$(si_has_text 98五笔)"
check "预览：方案列表" "yes" "$(ui_has textc '包含方案：wubi98、wubi98_pinyin')"
check "预览：新增文件数" "yes" "$(ui_has textc '新增 3 个文件')"
check "预览：不是覆盖自带方案，无该提示" "no" "$(ui_has_now textc 将覆盖自带方案)"
ui_tap text 导入
check "结果页" "yes" "$(si_wait_text 导入完成)"
if [[ "$(ui_has_now text 立即启用)" == yes ]]; then ui_tap text 立即启用; sleep 1.5; fi
ui_tap text 完成; sleep 1.5
settings_start schema
check "已装方案列表出现 98 五笔" "yes" "$(si_has_text 五笔98)"
si_gear 五笔拼音
check "自带方案的设置页没有删除入口" "no" "$(ui_has_now text 删除方案)"
si_gear 五笔98
check "用户导入的方案在设置页最下方有删除入口" "yes" "$(ui_has_now text 删除方案)"
# 五笔98 被「五笔98拼音」当主方案引用：先删混输方案，再删它
si_gear 五笔98拼音
ui_tap text 删除方案; sleep 1
check "删除前二次确认" "yes" "$(ui_has textc 不能撤销)"
ui_tap text 删除; sleep 4
si_gear 五笔98
ui_tap text 删除方案; sleep 1
ui_tap text 删除; sleep 4
settings_start schema
check "删除后列表里没有 98 五笔" "no" "$(ui_has text 五笔98)"
back_to_pad
check "删除后方案文件已清掉" "no" "$(si_user_file_exists wubi98.schema.toml)"
rm_doc wubi98.wpkg

section "[55] 导入方案：覆盖自带方案要二次确认、列表与显示名随之更新，「恢复自带版本」回到自带名"
[[ -n "${SI_TMP:-}" ]] || si_build_pkgs
si_clean
push_doc "$SI_TMP/override.wpkg" || die "推送 override.wpkg 失败"
si_open_import override.wpkg
check "预览：醒目写明将覆盖自带方案" "yes" "$(ui_has textc '将覆盖自带方案：wubi86_pinyin')"
ui_tap text 导入; sleep 1.5
check "覆盖自带方案先二次确认" "yes" "$(si_has_text 确认覆盖)"
ui_tap text 返回; sleep 1
check "返回后仍在预览" "yes" "$(ui_has text 导入)"
ui_tap text 取消; sleep 1.5
# 读用户层文件要走宿主页的命令通道：取消 → 回宿主页读 → 再来一遍到确认覆盖
back_to_pad
check "二次确认前（取消后）未落盘" "no" "$(si_user_file_exists wubi86_pinyin.schema.toml)"
si_open_import override.wpkg
ui_tap text 导入; sleep 1.5
ui_tap text 覆盖
check "确认后导入完成" "yes" "$(si_wait_text 导入完成)"
ui_tap text 完成; sleep 1.5
settings_start schema
check "覆盖后列表显示新名字（引擎缓存已失效）" "yes" "$(si_has_text 覆盖版五笔拼音)"
si_gear 覆盖版五笔拼音
check "覆盖了自带的设置页显示「恢复自带版本」" "yes" "$(ui_has_now text 恢复自带版本)"
ui_tap text 恢复自带版本; sleep 1
check "恢复前二次确认" "yes" "$(ui_has textc 回到应用自带的版本)"
ui_tap text 恢复; sleep 4
settings_start schema
check "恢复后列表回到自带名字" "yes" "$(si_has_text 五笔拼音)"
check "恢复后新名字消失" "no" "$(ui_has_now text 覆盖版五笔拼音)"
back_to_pad
check "恢复后用户层覆盖文件已删" "no" "$(si_user_file_exists wubi86_pinyin.schema.toml)"
rm_doc override.wpkg

section "[56] 导入方案：覆盖被自带混输引用的自带方案（pinyin）并遮住自带词库，可恢复"
[[ -n "${SI_TMP:-}" ]] || si_build_pkgs
si_clean
push_doc "$SI_TMP/override2.wpkg" || die "推送 override2.wpkg 失败"
si_open_import override2.wpkg
check "预览：将覆盖自带方案 pinyin" "yes" "$(ui_has textc '将覆盖自带方案：pinyin')"
check "预览：将遮住自带资源文件" "yes" "$(ui_has textc '将遮住自带资源文件 1 个')"
ui_tap text 导入; sleep 1.5
check "遮住自带资源也要二次确认" "yes" "$(si_has_text 确认覆盖)"
check "确认页写明遮住自带资源" "yes" "$(ui_has_now textc '将遮住应用自带的资源文件 1 个')"
ui_tap text 覆盖
check "导入完成" "yes" "$(si_wait_text 导入完成)"
ui_tap text 完成; sleep 1.5
back_to_pad
check "用户层有遮住自带词库的副本" "yes" "$(si_user_file_exists pinyin/rime_frost.dict.yaml)"
settings_start schema
check "覆盖 pinyin 后列表显示新名字" "yes" "$(si_has_text 新全拼)"
# 再导入引用 pinyin 的用户混输，然后删掉它：用户刻意做的 pinyin 覆盖不能被连带恢复
rm_doc override2.wpkg
push_doc "$SI_TMP/mymix.wpkg" || die "推送 mymix.wpkg 失败"
si_open_import mymix.wpkg
ui_tap text 导入
check "用户混输导入完成" "yes" "$(si_wait_text 导入完成)"
ui_tap text 完成; sleep 1.5
si_gear 我的混输
ui_tap text 删除方案; sleep 1
ui_tap text 删除; sleep 4
back_to_pad
check "删用户混输后混输已清掉" "no" "$(si_user_file_exists mymix.schema.toml)"
check "删用户混输后 pinyin 覆盖仍在" "yes" "$(si_user_file_exists pinyin.schema.toml)"
check "删用户混输后遮住自带词库的副本仍在" "yes" "$(si_user_file_exists pinyin/rime_frost.dict.yaml)"
si_gear 新全拼
ui_tap text 恢复自带版本; sleep 1
ui_tap text 恢复; sleep 6
settings_start schema
check "恢复后列表回到自带名字「全拼」" "yes" "$(si_has_text 全拼)"
check "恢复后新名字消失" "no" "$(ui_has_now text 新全拼)"
back_to_pad
check "恢复后方案覆盖文件已删" "no" "$(si_user_file_exists pinyin.schema.toml)"
check "恢复后遮住自带词库的副本一并清掉" "no" "$(si_user_file_exists pinyin/rime_frost.dict.yaml)"
rm_doc mymix.wpkg

section "[57] 导入方案：非方案包 zip 如实报失败"
[[ -n "${SI_TMP:-}" ]] || si_build_pkgs
push_doc "$SI_TMP/notpkg.zip" || die "推送 notpkg.zip 失败"
si_open_import notpkg.zip
check "非方案包 zip：如实报失败" "yes" "$(si_has_text 导入失败)"
check "失败原因写明不是方案包" "yes" "$(ui_has_now textc 不是有效的方案包)"
ui_tap text 知道了; sleep 1
rm_doc notpkg.zip
rm -rf "$SI_TMP"
back_to_pad
