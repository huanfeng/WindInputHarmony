#!/usr/bin/env bash
# 鸿蒙模拟器端到端输入测试：与安卓 scripts/emu-test.sh「同编号、同标题、同断言」，
# 经 hdc（scripts/hdc.sh，WIND_HDC_SSH 远端模式）在 DevEco 模拟器上点键盘、读宿主框内容。
# 用法与坑见 docs/e2e.md；编号对照见 docs/parity.md「端到端用例对照」。
#
# 用法：scripts/emu-test.sh [--skip-install] [--only 24,48c,58-61] [--list]
#   --only  只跑选中的分组（写法同安卓，见 emu-snapshot.awk）；[0] 前置与 [14] 收尾恒跑
#   --list  列出全部分组编号与标题后退出
# 每轮先把本脚本与 emu-cases/*.sh 拼成运行快照再执行；整轮在 scripts/emu-lock.sh 里（模拟器共用，按段独占）。
#
# 鸿蒙特有的做法（与安卓的差别）：
# · 宿主 = pages/dev/InputDev（EntryAbility 里的调试页），内容一变打 hilog（tag WindDev，InputDev <框名>="<JSON>"），
#   读框内容 = 取该框最后一行日志，比 dumpLayout 快一个数量级，也没有「空框把 placeholder 当 text」的坑
# · 点键 = uitest uiInput click；键盘是 Canvas 自绘，坐标由布局比例 + 面板位置算出（与安卓同一套权重）
# · 多条设备命令合并成一次 hdc shell（一次 hdc 是一次 ssh，慢）：dev() 攒、flush() 发，读取前自动 flush
# · 长按 + 横移 = uitest drag（先按住再移）；滑动 = uitest swipe。没有「按下 / 移动 / 抬起」分步注入的办法，
#   多段路径手势（上滑后左移、左滑又回起点…）只能近似或标 SKIP（[48d]：uinput 手写笔的每段 -m 都是自成一次的完整手势，实测）
# · 改输入法沙箱里的配置 / 读文件：宿主页 InputDev 的命令通道（run_cmd / kb_cmd / read_file，见 InputDev.ets 文件头与 docs/e2e.md）
# · 读界面：uitest dumpLayout（ui_dump / ui_find / ui_tap / ui_has / cand_texts / ui_bg）——设置页与面板格子、键、候选都是 ArkUI 节点
# · 设置页 / 文件选择器 / 横屏等要换页的分组：settings_start、back_to_pad（重起进程，见 docs/e2e.md 坑 14）
set -uo pipefail

ONLY=""; LIST=0; SKIP_INSTALL=0
ORIG_ARGS=("$@")
while [[ $# -gt 0 ]]; do
    case "$1" in
        --skip-install) SKIP_INSTALL=1; shift ;;
        --only) ONLY="$2"; shift 2 ;;
        --list) LIST=1; shift ;;
        -h|--help) sed -n '1,19p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done
ROOT="${EMU_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

if [[ -z "${EMU_SNAPSHOT:-}" ]]; then
    if (( LIST )); then
        awk -v root="$ROOT" -v only="" -f "$ROOT/scripts/emu-snapshot.awk" "$ROOT/scripts/emu-test.sh" \
            | grep -oE '^(section|skip_section) "\[[0-9]+[a-z]*\][^"]*' | sed -E 's/^(section|skip_section) "//'
        exit 0
    fi
    snap_dir="$(mktemp -d "${TMPDIR:-/tmp}/emu-test.XXXXXX")"
    awk -v root="$ROOT" -v only="$ONLY" -f "$ROOT/scripts/emu-snapshot.awk" "$ROOT/scripts/emu-test.sh" \
        > "$snap_dir/emu-test.sh" || { echo "生成运行快照失败" >&2; exit 1; }
    [[ -n "$ONLY" ]] && echo "只跑：$(grep -oE '^(section|skip_section) "\[[0-9]+[a-z]*\]' "$snap_dir/emu-test.sh" | sed -E 's/^(section|skip_section) "//' | paste -sd' ' -)"
    # 整轮独占模拟器
    EMU_SNAPSHOT=1 EMU_ROOT="$ROOT" exec "$ROOT/scripts/emu-lock.sh" bash "$snap_dir/emu-test.sh" "${ORIG_ARGS[@]}"
fi
snap_self="$(dirname "$0")"
[[ "$(basename "$snap_self")" == emu-test.?????? ]] && rm -rf "$snap_self"

# 跑模拟器的 Windows 机（user@host）。本机固定值可写进 scripts/local.env（不进仓库）。
[[ -f "$ROOT/scripts/local.env" ]] && source "$ROOT/scripts/local.env"
: "${WIND_HDC_SSH:?设 WIND_HDC_SSH=user@windows-host，或写进 scripts/local.env}"
export WIND_HDC_SSH
HDC="$ROOT/scripts/hdc.sh"
PKG=com.windinput.ime

TOP_PID=$$
trap 'exit 1' TERM
die() { echo "$*" >&2; kill -s TERM "$TOP_PID" 2>/dev/null; exit 1; }

# ── 设备命令：攒一批、一次发 ───────────────────────────────────────────
# cmd.exe 的命令行上限约 8191 字符，攒到 3000 就先发
# 队列放文件：读框的 get_pad_text 常在 $(...) 子 shell 里调用，变量里的队列清了不会传回父 shell，命令会被重发
PENDF="$(mktemp "${TMPDIR:-/tmp}/emu-pend.XXXXXX")"
trap 'rm -f "$PENDF"' EXIT
flush() {
    [[ -s "$PENDF" ]] || return 0
    local c; c="$(cat "$PENDF")"; : > "$PENDF"
    "$HDC" shell "$c" >/dev/null 2>&1
}
dev() { printf '%s; ' "$1" >> "$PENDF"; (( $(stat -c%s "$PENDF") > 3000 )) && flush; return 0; }
dsleep() { dev "sleep $1"; }
hd() { flush; "$HDC" shell "$1" 2>/dev/null | tr -d '\r'; }   # 立即执行并取输出

# ── 几何：1280x2832 px，density 3.5 px/vp（60vp 行高 = 210px）──────────
W=1280; H=2832
D="${EMU_DENSITY:-3.5}"
# 系统面板（键盘下方地球 / 语音一排）压在面板底部的高度 px：ImeController.querySystemInset 取到的值，模拟器 157
SYS_INSET="${EMU_SYS_INSET:-157}"
ROWPX="$(awk -v d="$D" 'BEGIN{ printf "%d", 60 * d + 0.5 }')"
KBBOTTOM=$(( H - SYS_INSET ))
KBTOP=$(( KBBOTTOM - 4 * ROWPX ))
# 条区 = 编码行 19vp + 候选行 38vp；候选行中心在键盘顶上方半个主行，编码行中心在其上
MAINROW="$(awk -v d="$D" 'BEGIN{ printf "%d", 38 * d + 0.5 }')"
CODEROW="$(awk -v d="$D" 'BEGIN{ printf "%d", 19 * d + 0.5 }')"
BARY=$(( KBTOP - MAINROW / 2 ))
CODEBARY=$(( KBTOP - MAINROW - CODEROW / 2 ))
# 工具栏第 i 个图标（0 起）中心 x：左留白 10vp + 每格 49vp（BarView.TOOLBAR_*）
tb_x() { awk -v d="$D" -v i="$1" 'BEGIN{ printf "%d", (10 + 49 * i + 24.5) * d }'; }
vp() { awk -v d="$D" -v v="$1" 'BEGIN{ printf "%d", v * d }'; }

ROW_KEYS=(
    "q w e r t y u i o p"
    "_SP_ a s d f g h j k l _SP_"
    "SHIFT z x c v b n m BS"
    "SYMPAGE SYM COMMA SPACE PERIOD LANG ENTER"
)
ROW_W=(
    "1 1 1 1 1 1 1 1 1 1"
    "0.5 1 1 1 1 1 1 1 1 1 0.5"
    "1.5 1 1 1 1 1 1 1 1.5"
    "1.35 1.15 1 2.95 1 1.15 1.4"
)
NROWS=${#ROW_KEYS[@]}
declare -A KX KY
init_keys() {
    local r keys weights name
    for ((r = 0; r < NROWS; r++)); do
        while read -r name x y; do KX[$name]=$x; KY[$name]=$y; done < <(awk -v ks="${ROW_KEYS[$r]}" -v ws="${ROW_W[$r]}" \
            -v W="$W" -v kb="$KBBOTTOM" -v n="$NROWS" -v r="$r" -v rp="$ROWPX" 'BEGIN{
            nk = split(ks, k, " "); split(ws, a, " "); total = 0
            for (i = 1; i <= nk; i++) total += a[i]
            unit = W / total; x = 0
            cy = int(kb - (n - r - 0.5) * rp)
            for (i = 1; i <= nk; i++) { printf "%s %d %d\n", k[i], int(x + a[i] * unit / 2), cy; x += a[i] * unit }
        }')
    done
}
init_keys

key_center() { echo "${KX[$1]:-} ${KY[$1]:-}"; }
tap_xy() { dev "uitest uiInput click $1 $2"; dsleep "${3:-0.3}"; }
tap_key() {
    [[ -n "${KX[$1]:-}" ]] || die "未知键位: $1"
    tap_xy "${KX[$1]}" "${KY[$1]}"
}
# 连点多个键：tap_keys a a SPACE
tap_keys() { local k; for k in "$@"; do tap_key "$k"; done; }

# 非字母层：行号(0 起) + 行权重 + 下标（权重与布局 TOML 同步，同安卓）
SYM_W=(
    "1 1 1 1 1 1 1 1 1 1"
    "1 1 1 1 1 1 1 1 1 1"
    "1.5 1 1 1 1 1 1 1.5"
    "1.35 1.15 1 5.1 1.4"
)
NUM_W="1 1.4 1.4 1.4 1"
tap_cell() {   # 行号 权重串 下标
    local cx cy
    cx="$(awk -v ws="$2" -v idx="$3" -v W="$W" 'BEGIN{
        n = split(ws, a, " "); total = 0
        for (i = 1; i <= n; i++) total += a[i]
        unit = W / total; x = 0
        for (i = 1; i <= idx; i++) x += a[i] * unit
        printf "%d", int(x + a[idx+1] * unit / 2) }')"
    cy=$(( KBBOTTOM - (4 - $1) * ROWPX + ROWPX / 2 ))
    tap_xy "$cx" "$cy"
}
# 候选条第 n 项（0 起）：候选块宽度不等，按 ~130px 起、每项 ~170px 粗估（候选窄时够用）
tap_candidate() { tap_xy $(( 130 + $1 * 170 )) "$BARY" 0.5; }

# ── 读宿主框 ──────────────────────────────────────────────────────────
# 宿主 InputDev 每个框内容一变就打一行 hilog：InputDev <框名>="<JSON>"。
# PAD = 当前测试框（默认 multi = 安卓 TestPad「普通」场景：多行，回车换行）
PAD=multi
pad_py='
import sys, json, re
name = sys.argv[1]
last = None
for line in sys.stdin:
    m = re.search(r"InputDev " + re.escape(name) + r"=(\".*\")\s*$", line)
    if m: last = m.group(1)
sys.stdout.write("" if last is None else json.loads(last))
'
get_pad_text() {   # [框名]
    hd "sleep 0.6; hilog -x -T WindDev" | python3 -I -c "$pad_py" "${1:-$PAD}"
}
get_sel() {   # 多行框最后一次选区回报 "起,止"
    hd "sleep 0.6; hilog -x -T WindDev" | grep -E 'InputDev msel=' | tail -1 | sed -E 's/.*msel=//'
}
wait_pad_match() {   # pattern
    local i t
    for ((i = 0; i < 10; i++)); do
        t="$(get_pad_text)"
        printf '%s' "$t" | grep -qP "$1" && break
        sleep 0.3
    done
    printf '%s' "$t"
}

# 宿主控件中心（启动时从 dumpLayout 取一次，之后用常量）
declare -A WX WY
load_widgets() {
    local out
    out="$(hd "uitest dumpLayout -p /data/local/tmp/wl.json >/dev/null; cat /data/local/tmp/wl.json" | python3 -I -c '
import sys, json
t = sys.stdin.read()
d = json.loads(t[t.index("{"):])
def walk(n):
    a = n["attributes"]
    if a.get("pagePath") == "pages/dev/InputDev" or True:
        i = a.get("id", ""); b = a.get("bounds", "")
        if i in ("single","multi","password","number","sentence","search","clear","fill","probe","cfgon","cfgoff","wubi","cmd") and b:
            x1,y1,x2,y2 = [int(v) for v in b.replace("][",",").strip("[]").split(",")]
            print(i, (x1+x2)//2, (y1+y2)//2)
    for c in n.get("children", []): walk(c)
walk(d)
')"
    local id x y
    while read -r id x y; do WX[$id]=$x; WY[$id]=$y; done <<< "$out"
    [[ -n "${WX[multi]:-}" && -n "${WX[clear]:-}" ]] || die "找不到 InputDev 的控件（宿主页没起来？）"
}
tap_field() { tap_xy "${WX[$1]}" "${WY[$1]}" 0.6; }
open_dev() {
    hd "aa start -a EntryAbility -b $PKG --ps page pages/dev/InputDev" >/dev/null
    sleep 1.5
}
# 清空所有框 + 点回测试框（键盘弹出）。clear 按钮不抢焦点，键盘不收；点框保证有焦点。
# 先清 hilog 再点 clear：clear 打的 `=""` 是读框的基线
reset_pad() {
    dev "hilog -r >/dev/null"
    tap_xy "${WX[clear]}" "${WY[clear]}" 0.4
    tap_field "${1:-$PAD}"
    dsleep 0.4
    flush
}
# 切换宿主框场景（安卓 tap_text "密码" 等）
use_field() { PAD="$1"; }

FAILED=0; PASSED=0; SKIPPED=0
G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; C=$'\e[36m'; D_=$'\e[90m'; N=$'\e[0m'
SECTION_NAME=""; SECTION_T0=$SECONDS; SECTION_TIMES=()
section_end() {
    [[ -n "$SECTION_NAME" ]] || return 0
    local dt=$(( SECONDS - SECTION_T0 ))
    echo "  ${D_}（${dt}s）${N}"
    SECTION_TIMES+=("$dt	$SECTION_NAME")
}
section() { section_end; SECTION_NAME="$1"; SECTION_T0=$SECONDS; echo; echo "${Y}$1${N}"; }
# 平台不适用 / 暂未覆盖的分组：占位输出，计入汇总（原因写在第二个参数）
skip_section() { section_end; SECTION_NAME=""; echo; echo "${Y}$1${N}"; echo "  ${C}SKIP${N}  $2"; SKIPPED=$((SKIPPED + 1)); }

check() {   # case expected actual
    if [[ "$3" == "$2" ]]; then echo "  ${G}PASS${N}  $1 => '$3'"; PASSED=$((PASSED + 1))
    else echo "  ${R}FAIL${N}  $1 期望 '$2' 实得 '$3'"; FAILED=$((FAILED + 1)); fi
}
check_match() {   # case pattern actual
    if printf '%s' "$3" | grep -qP "$2"; then echo "  ${G}PASS${N}  $1 => '$3'"; PASSED=$((PASSED + 1))
    else echo "  ${R}FAIL${N}  $1 期望匹配 /$2/ 实得 '$3'"; FAILED=$((FAILED + 1)); fi
}
CN='^[\x{4e00}-\x{9fa5}]$'
CN_PLUS='^[\x{4e00}-\x{9fa5}]+$'

# ── 环境准备 ──────────────────────────────────────────────────────────
hd "echo up" | grep -q up || die "hdc 不通（WIND_HDC_SSH=$WIND_HDC_SSH）"
if (( ! SKIP_INSTALL )); then
    echo "${C}构建、签名并安装...${N}"
    ( cd "$ROOT" && scripts/check.sh arkts ) >/dev/null || { echo "构建失败" >&2; exit 1; }
    ( cd "$ROOT" && scripts/sign-debug.sh ) >/dev/null 2>&1 || { echo "签名失败" >&2; exit 1; }
    "$HDC" install >/dev/null 2>&1 || { echo "安装失败" >&2; exit 1; }
fi
# 屏幕会息屏（实测整轮中途黑屏：点击全落空、读框读到旧值），开跑前唤醒并把息屏时间拉到 1 小时，收尾恢复
hd "power-shell wakeup; power-shell timeout -o 3600000" >/dev/null
trap 'hd "power-shell timeout -r" >/dev/null 2>&1; rm -f "$PENDF"' EXIT
# 装包后 force-stop 会让系统输入法回落，重新启用并切到清风
hd "aa force-stop $PKG; ime -e $PKG -f; ime -s $PKG" >/dev/null
sleep 1
hd "ime -g" | grep -q "$PKG" || die "当前输入法不是本应用"
open_dev
load_widgets
# 测试基线（同安卓开跑前钉的那几项）：经宿主页按钮走设置 App ↔ 输入法 RPC（输入法沙箱 shell 读写不了）——
# mobile/keyboard.toml 写 candidate_comment=false + number_page=full，活跃方案钉成五笔 wubi86。
# 先点一下输入框把输入法进程拉起来（RPC 要对端在），Back 收键盘露出下方的按钮再点
setup_baseline() {
    tap_field multi; dsleep 3
    dev "uitest uiInput keyEvent Back"; dsleep 1
    tap_xy "${WX[cfgon]}" "${WY[cfgon]}" 2.5
    tap_xy "${WX[wubi]}" "${WY[wubi]}" 3
    flush
}
setup_baseline
echo "几何: ${W}x${H} density=$D 行高=$ROWPX 键盘顶=$KBTOP 候选y=$BARY 编码栏y=$CODEBARY"

# 活跃方案快照：核心配置在 IME 进程沙箱里，shell 读不到——这里只能用行为判（[0] 探针 / [14] 收尾），
# 见 docs/e2e.md「读不到配置」
echo "${D_}（跑完后用 aa + 空格再探一次中文，守「不改变活跃方案」）${N}"

section "[0] 前置：确保中文方案"
probe_chinese() {
    reset_pad
    tap_keys a a SPACE
    local t; t="$(get_pad_text)"
    printf '%s' "$t" | grep -qP "$CN" && printf '%s' "$t"
}
# 核心异步构造，未就绪时字母直接上屏（与「非中文方案」现象相同）：先重试等就绪再下结论
wait_chinese() {
    local tries="${1:-6}" i t
    for ((i = 0; i < tries; i++)); do
        t="$(probe_chinese)"
        [[ -n "$t" ]] && { printf '%s' "$t"; return; }
        sleep 2
    done
}
probe="$(wait_chinese)"
if [[ -z "$probe" ]]; then
    echo "  ${Y}等不到中文候选，判定为非中文模式，点中英键切回${N}"
    reset_pad; tap_key LANG; sleep 3
    probe="$(wait_chinese 3)"
fi
check_match "已处于中文方案" "$CN" "$probe"

wait_english() {
    local i t
    for ((i = 0; i < 6; i++)); do
        reset_pad
        tap_keys h i SPACE
        t="$(get_pad_text)"
        printf '%s' "$t" | grep -qP '^[Hh]i ' && { reset_pad; printf '%s' "$t"; return; }
        sleep 2
    done
}

# ── 通用测试命令通道（InputDev 的 cmd 框，见 pages/dev/InputDev.ets 文件头）──────────────────
# 输入法沙箱 hdc shell 读写不了，配置经「inputText 灌 cmd 框 → 点 run → 设置 App ↔ 输入法 RPC」改。
# 命令之间逗号隔开、参数里不出现空格 / 引号 / 管道符（远端是 Windows cmd shell，设备上又是 sh），载荷用 base64；值里的「~」在设备侧换成「,」。
CMD_N=0
run_cmd() {   # 命令串 [等待秒数，默认 30]：执行并等到「cmd done」；返回时键盘已被回车提交收起
    local i last; flush
    hd "hilog -r" >/dev/null
    tap_xy "${WX[cmd]}" "${WY[cmd]}" 0.8
    dev "uitest uiInput inputText ${WX[cmd]} ${WY[cmd]} $1"; dsleep "$(awk -v n="${#1}" 'BEGIN{ printf "%.1f", 0.8 + n * 0.055 }')"
    key_event 2054
    flush
    for ((i = 0; i < ${2:-30}; i++)); do
        last="$(hd "hilog -x -T WindDev" | grep -E 'InputDev cmd done' | tail -1)"
        [[ -n "$last" ]] && return 0
        sleep 1
    done
    echo "  ${R}命令通道超时：$1${N}" >&2
    return 1
}
b64() { printf '%s' "$1" | base64 -w0; }
kb_cmd() { run_cmd "$1"; kb_reshow; }   # 写 keyboard.toml 的命令：键盘项在输入法下次弹键盘时才重读
# 让输入法重读 keyboard.toml：run_cmd 的回车提交已经把键盘收了（再按 Back 会退出宿主页），点测试框重新弹出即可
kb_reshow() { tap_field "$PAD"; dsleep 1.5; flush; }
# 读输入法沙箱里的文件：行 `InputDev fread={"text":"…","stat":{…}}` → 文本
file_exists() {   # 根/路径 → yes / no（只看状态，大文件也准；read_file 受 hilog 单行约 4KB 限制）
    run_cmd "fstat:$1" >/dev/null
    hd "hilog -x -T WindDev" | grep 'InputDev fstat=' | tail -1 | sed -E 's/.*InputDev fstat=//' | python3 -I -c '
import sys, json
try:
    sys.stdout.write("yes" if json.loads(sys.stdin.read().strip())["exists"] else "no")
except Exception:
    sys.stdout.write("no")
'
}

read_file() {   # 根/路径（hilog 单行约 4KB：大文件读回会截断成空，判存在用 file_exists）
    run_cmd "fread:$1" >/dev/null
    hd "hilog -x -T WindDev" | grep 'InputDev fread=' | tail -1 | sed -E 's/.*InputDev fread=//' | python3 -I -c '
import sys, json
t = sys.stdin.read().strip()
try:
    d = json.loads(t)
    sys.stdout.write(d["text"] if d["stat"]["exists"] else "")
except Exception:
    pass
'
}

# ── 读界面节点（uitest dumpLayout）：设置页是 ArkUI 原生控件，文字 / id 都在；面板有 accessibilityText 的也在 ──
UIF="$(mktemp "${TMPDIR:-/tmp}/emu-ui.XXXXXX")"
trap 'hd "power-shell timeout -r" >/dev/null 2>&1; rm -f "$PENDF" "$UIF"' EXIT
ui_dump() { hd "uitest dumpLayout -p /data/local/tmp/wl.json >/dev/null; cat /data/local/tmp/wl.json" > "$UIF"; }
# 节点中心：ui_find <text|textc|desc|descc|id|idc> <值> → "cx cy x1 y1 x2 y2"（c 结尾 = 子串；只取有面积、在屏内的，多个取最靠前）
ui_find() {
    python3 -I -c '
import sys, json
import os
SW, SH = int(os.environ.get("UI_W", "1280")), int(os.environ.get("UI_H", "2832"))
kind, val = sys.argv[1], sys.argv[2]
ymin = int(sys.argv[4]) if len(sys.argv) > 4 and sys.argv[4] else -1
ymax = int(sys.argv[5]) if len(sys.argv) > 5 and sys.argv[5] else 99999
t = open(sys.argv[3], encoding="utf-8").read()
try:
    d = json.loads(t[t.index("{"):])
except Exception:
    sys.exit(0)
hit = []
def walk(n):
    a = n.get("attributes", {})
    b = a.get("bounds", "")
    try:
        x1, y1, x2, y2 = [int(v) for v in b.replace("][", ",").strip("[]").split(",")]
    except Exception:
        x1 = y1 = x2 = y2 = 0
    f = {"text": a.get("text", ""), "desc": a.get("description", ""), "id": a.get("id", "")}
    sub = kind in ("textc", "descc", "idc")
    k = kind[:-1] if sub else kind
    v = f.get(k, "")
    ok = (val in v) if sub else (v == val)
    if ok and x2 > x1 and y2 > y1 and x2 > 0 and y2 > 0 and x1 < SW and y1 < SH and ymin <= (y1 + y2) // 2 <= ymax:
        hit.append((x1, y1, x2, y2))
    for c in n.get("children", []): walk(c)
walk(d)
if hit:
    x1, y1, x2, y2 = hit[0]
    print((x1 + x2) // 2, (y1 + y2) // 2, x1, y1, x2, y2)
' "$1" "$2" "$UIF" "${3:-}" "${4:-}"
}
# 点节点（最多等 ~5 秒界面稳定）：ui_tap text 恢复默认 → 成功 0，找不到 1
ui_tap() {
    local i r
    for ((i = 0; i < 7; i++)); do
        ui_dump; r="$(ui_find "$1" "$2")"
        if [[ -n "$r" ]]; then
            set -- $r; tap_xy "$1" "$2" "${UI_WAIT:-1}"; flush; return 0
        fi
        sleep 0.7
    done
    echo "  ${D_}找不到节点 $1=$2${N}" >&2
    return 1
}
ui_tap_once() {   # 点节点，只读一次界面（可选的弹框用：有就点、没有就算了）
    local r; ui_dump; r="$(ui_find "$1" "$2")"
    [[ -n "$r" ]] || return 1
    set -- $r; tap_xy "$1" "$2" 1; flush
}
ui_has() {   # 界面上有没有 → yes / no（等界面稳定，最多约 5 秒）
    local i
    for ((i = 0; i < 7; i++)); do
        ui_dump
        [[ -n "$(ui_find "$1" "$2")" ]] && { echo yes; return; }
        sleep 0.7
    done
    echo no
}
# 一个条带（纵坐标范围）里的全部文字，按从左到右（候选条、面板标题行等）
ui_band_texts() {   # ymin ymax
    python3 -I -c '
import sys, json
ymin, ymax = int(sys.argv[1]), int(sys.argv[2])
t = open(sys.argv[3], encoding="utf-8").read()
try: d = json.loads(t[t.index("{"):])
except Exception: sys.exit(0)
out = []
def walk(n):
    a = n.get("attributes", {})
    if a.get("type") == "Text" and a.get("text") and a.get("id", "") == "":
        try: x1, y1, x2, y2 = [int(v) for v in a["bounds"].replace("][", ",").strip("[]").split(",")]
        except Exception: x1 = y1 = x2 = y2 = -1
        if ymin <= (y1 + y2) // 2 <= ymax and x2 > x1: out.append((x1, a["text"]))
    for c in n.get("children", []): walk(c)
walk(d)
for x, tx in sorted(out): print(tx)
' "$1" "$2" "$UIF"
}
# 候选条（条区候选行）里的候选，从左到右一行一个（读 dumpLayout 的虚拟节点，比按坐标估算准）
cand_texts() { ui_dump; ui_band_texts $(( BARY - MAINROW / 2 + 10 )) $(( BARY + MAINROW / 2 - 10 )); }
# 点候选条里文字为 $1 的候选
tap_cand_text() { ui_dump; local r; r="$(ui_find text "$1" $(( BARY - MAINROW / 2 )) $(( BARY + MAINROW / 2 )))"; [[ -n "$r" ]] || return 1; set -- $r; tap_xy "$1" "$2" 0.6; flush; }
# 文字所在的面板格（最小的有底色的容器）的底色；选中 / 当前态靠它区分
ui_bg() {
    python3 -I -c '
import sys, json
val = sys.argv[1]
t = open(sys.argv[2], encoding="utf-8").read()
try: d = json.loads(t[t.index("{"):])
except Exception: sys.exit(0)
nodes = []
def walk(n):
    a = n.get("attributes", {})
    try: x1, y1, x2, y2 = [int(v) for v in a["bounds"].replace("][", ",").strip("[]").split(",")]
    except Exception: x1 = y1 = x2 = y2 = 0
    nodes.append((x1, y1, x2, y2, a.get("backgroundColor", ""), a.get("text", ""), a.get("type", "")))
    for c in n.get("children", []): walk(c)
walk(d)
tx = [n for n in nodes if n[5] == val and n[6] == "Text" and n[2] > n[0] and n[1] > 1500]
if not tx: sys.exit(0)
x1, y1, x2, y2 = tx[0][:4]
best = None
for n in nodes:
    if n[4] not in ("", "#00000000") and n[0] <= x1 and n[1] <= y1 and n[2] >= x2 and n[3] >= y2:
        if best is None or (n[2] - n[0]) * (n[3] - n[1]) < (best[2] - best[0]) * (best[3] - best[1]): best = n
print(best[4] if best else "")
' "$1" "$UIF"
}
ui_has_scroll() {   # 界面上有没有（找不到就往下翻，最多 4 屏）→ yes / no
    local i
    for ((i = 0; i < 5; i++)); do
        ui_dump
        [[ -n "$(ui_find "$1" "$2")" ]] && { echo yes; return; }
        ui_scroll
    done
    echo no
}
ui_has_now() { [[ -n "$(ui_find "$1" "$2")" ]] && echo yes || echo no; }   # 用刚 dump 的，不等
ui_all_texts() {   # 当前 dump 里全部文字（一行一个），断言「没有某段话」用
    python3 -I -c '
import sys, json
t = open(sys.argv[1], encoding="utf-8").read()
try: d = json.loads(t[t.index("{"):])
except Exception: sys.exit(0)
def walk(n):
    a = n.get("attributes", {})
    for k in ("text", "description"):
        if a.get(k): print(a[k])
    for c in n.get("children", []): walk(c)
walk(d)
' "$UIF"
}
# 设置 App 与 InputDev 都是 EntryAbility 的页面，onNewWant 不换页：切页必须重起进程（force-stop 整个包，输入法随之重启，
# 要重新启用 + 切到清风，否则设置页连不上输入法进程）。page [sub] [detail]
settings_start() {
    hd "aa force-stop $PKG; ime -e $PKG -f; ime -s $PKG" >/dev/null
    sleep 1.5
    local a=""
    [[ -n "${1:-}" ]] && a="--ps settings_page $1"
    [[ -n "${2:-}" ]] && a+=" --ps settings_sub $2"
    [[ -n "${3:-}" ]] && a+=" --ps settings_detail $3"
    hd "aa start -a EntryAbility -b $PKG $a" >/dev/null
    sleep 4
    # 新装的包先过首次使用的隐私提示（每轮只处理一次，[76a] 自己要测这个提示）
    if [[ -z "${CONSENT_OK:-}" ]]; then
        CONSENT_OK=1
        ui_tap_once text 同意 && sleep 3
    fi
    return 0
}
# 把本机文件放到设备的「下载」目录（文件选择器里看得到）：先 scp 到 Windows 机，再 hdc file send
DOC_DIR=/storage/media/100/local/files/Docs/Download
push_doc() {
    local name; name="$(basename "$1")"
    ssh "$WIND_HDC_SSH" "if not exist C:\\tmp\\wind mkdir C:\\tmp\\wind" >/dev/null 2>&1
    scp -q "$1" "$WIND_HDC_SSH:C:/tmp/wind/$name" || return 1
    "$HDC" file send "C:\\tmp\\wind\\$name" "$DOC_DIR/$name" >/dev/null 2>&1
}
rm_doc() { hd "rm -f $DOC_DIR/$1" >/dev/null; }
# 设置页往下翻一屏
ui_scroll() { swipe_xy 640 2300 640 900 1500 0.8; flush; }
# 点节点；找不到就往下翻（最多 $3 屏，默认 6）再找：ui_tap_scroll <text|id|…> <值> [屏数]
ui_tap_scroll() {
    local i r k="$1" v="$2" n="${3:-6}"
    for ((i = 0; i <= n; i++)); do
        ui_dump; r="$(ui_find "$k" "$v" 250 2700)"
        if [[ -n "$r" ]]; then set -- $r; tap_xy "$1" "$2" 1; flush; return 0; fi
        ui_scroll
    done
    echo "  ${D_}翻了 $n 屏也没找到 $k=$v${N}" >&2
    return 1
}
# 设置页点返回（系统返回键）
ui_back() { dev "uitest uiInput keyEvent Back"; dsleep 1; flush; }
# 回到宿主页并重新弹键盘
back_to_pad() { restart_pad; }

# ── 手势 ─────────────────────────────────────────────────────────────
# swipe 速度单位 px/s（实测 ≥3000 时耗时随之变短；800px：3000→0.6s、40000→0.2s），可用来控制滑动快慢
swipe_xy() { dev "uitest uiInput swipe $1 $2 $3 $4 ${5:-1200}"; dsleep "${6:-0.8}"; }
hold_xy() { dev "uitest uiInput longClick $1 $2"; dsleep 0.8; }                   # 按住不动再抬手
drag_xy() { dev "uitest uiInput drag $1 $2 $3 $4 ${5:-300}"; dsleep 0.8; }        # 先按住（长按弹出气泡）再移动到终点抬手
# 长按字母键 + 横移 dx_dp（0 = 不动抬手）
longpress_to() {
    local k="$1" dx="$2" kx ky mx
    kx="${KX[$k]}"; ky="${KY[$k]}"
    if [[ "$dx" == 0 ]]; then hold_xy "$kx" "$ky"
    else mx=$(( kx + $(vp "$dx") )); drag_xy "$kx" "$ky" "$mx" "$ky"; fi
}
swipe_sym() { local kx="${KX[$1]}" ky="${KY[$1]}"; swipe_xy "$kx" "$ky" "$kx" $(( ky - ROWPX * 3 / 2 )) 1200 0.8; }
# 物理键盘键码（OpenHarmony KeyCode）：A=2017 … Z=2042，空格 2050，退格 2055，回车 2054，方向键左 2014
key_event() { dev "uitest uiInput keyEvent $*"; dsleep 0.4; }
PHY_A=2017; PHY_B=2018; PHY_H=2024; PHY_I=2025; PHY_SPACE=2050; PHY_LEFT=2014; PHY_RIGHT=2015; PHY_SHIFT_L=2047
# 「123」：出厂默认先进九宫数字（number_page=pad9），setup_baseline 经 RPC 写 number_page=full 钉成全键盘 123 层
# （同安卓 emu-test 的基线），所以 SYM 直达全键盘 123 层，「返回」回字母层。
# 辅助名保留，让各用例的意图读得出来
full123() { tap_key SYM; }
leave123() { tap_cell 3 "${SYM_W[3]}" 1; }
# 面板返回键 / header
PANELBACKX="$(vp 26)"
PANELHDRY=$(( KBTOP - (MAINROW + CODEROW) / 2 ))
panel_back() { tap_xy "$PANELBACKX" "$PANELHDRY" 0.8; }
# 工具栏 / 快捷面板
tb_tap() { tap_xy "$(tb_x "$1")" "$BARY" 0.8; }      # 条区（无编码）工具栏第 i 个图标。鸿蒙工具栏图标按 TOOLBAR_ICON_VP 摆
# 快捷面板（4 列 × 3 行，格中心）：行 0 起
quick_cell() { tap_xy $(( W * (2 * $2 + 1) / 8 )) $(( KBTOP + 141 + 247 * $1 )) 0.8; }
# 编辑面板（4 列 × 3 行 + 底行撤销 / 重做，行高同键行）
edit_cell() { tap_xy $(( W * (2 * $2 + 1) / 8 )) $(( KBTOP + ROWPX * (2 * $1 + 1) / 2 )) 0.5; }
# 符号页 10 列格 / 底栏
sym_cell() { tap_xy $(( W * (2 * $2 + 1) / 20 )) $(( KBTOP + ROWPX * (2 * $1 + 1) / 2 )) 0.4; }
SYM_LOCK_X=$(( W * 80 / 100 )); SYM_BS_X=$(( W * 925 / 1000 )); SYM_BACK_X=$(( W * 75 / 1000 ))
SYM_BOTTOM_Y=$(( KBBOTTOM - ROWPX / 2 ))
# 面板窗口顶（px）：取 dumpLayout 里 pages/Keyboard 根节点的 top；面板收起时取不到 → 空
panel_top() {
    hd "uitest dumpLayout -p /data/local/tmp/wl.json >/dev/null; cat /data/local/tmp/wl.json" | python3 -I -c '
import sys, json
t = sys.stdin.read()
try:
    d = json.loads(t[t.index("{"):])
except Exception:
    sys.exit(0)
def walk(n):
    a = n["attributes"]
    if a.get("pagePath") == "pages/Keyboard":
        print(a["bounds"].replace("][", ",").strip("[]").split(",")[1]); return True
    for c in n.get("children", []):
        if walk(c): return True
    return False
walk(d)
'
}
# 重启输入法进程（force-stop 整个包，系统会回落到别的输入法，必须重新启用 + 切到清风），回到 InputDev
restart_pad() {
    hd "aa force-stop $PKG; ime -e $PKG -f; ime -s $PKG" >/dev/null
    sleep 1.5; open_dev; load_widgets
}
# 空格上屏后上屏侧「联想」把条区占着；点一下输入框让光标动 → 联想 / 组合作废
tap_edit() { tap_field "$PAD"; dsleep 0.8; }
# 收起联想 / 作废组合：安卓靠「点输入框」回调；鸿蒙只认光标位置变化，点在原位不动、方向键又被输入法吃掉，
# 所以用 [34] 的办法：Back 收键盘再点输入框弹出（onFinishInputView 清联想）。键盘层（123 / 九宫）不随之复位
settle_bar() {
    dev "uitest uiInput keyEvent Back"; dsleep 1
    tap_field "$PAD"; dsleep 1
}

# ── 退格手势 ──
# 鸿蒙只有 swipe（单段直线），没有「按下 / 移动 / 抬起」分步注入：多段路径手势（上滑后左移、左滑又回起点）
# 用单段终点近似或 SKIP。位移 dp 换 px。swipe 速度 px/s，位移 ≈210px 取 800 ≈ 0.3s（同安卓 300ms）
bs_gesture() {   # "dx,dy"（dp）；多段只取最后一段终点（近似）
    local last="${!#}" dx dy
    dx="${last%,*}"; dy="${last#*,}"
    swipe_xy "${KX[BS]}" "${KY[BS]}" $(( KX[BS] + $(vp "$dx") )) $(( KY[BS] + $(vp "$dy") )) 800 0.7
}
three_chars_cursor_mid() {
    reset_pad
    tap_keys a a SPACE a a SPACE a a SPACE
    tap_edit; dsleep 0.8
    key_event $PHY_LEFT; dsleep 0.3
    pad3="$(get_pad_text)"
}

# 标点态（中 / 英标点）持久、且切中英再切回会回到记着的那个：别的会话或上一轮中断留下英文标点，[4][21][23][25][37] 会整片失败——
# 逗号出半角就经快捷面板拨回中文标点（[21e] 的中英往返之后再调一次）
ensure_cn_punct() {
    reset_pad; tap_key COMMA
    if [[ "$(get_pad_text)" == "," ]]; then
        echo "  ${D_}逗号出半角：标点态是英文标点，经快捷面板拨回中文标点${N}"
        settle_bar; tb_tap 0; sleep 0.8; ui_tap text 中文标点; panel_back
    fi
    reset_pad
}
# 五笔的方案覆盖清回出厂：[58]–[61] 中途被打断会留下 [punct] mode = "english" 之类的覆盖，而那组又是
# 「备份 → 跑 → 写回」，残留会一轮轮传下去——表现为切一次方案标点就回到英文（[22]→[23]、[4]、[25]、[37]）
run_cmd "fdel:user/schema_overrides/wubi86.toml" 40
run_cmd "reload" 40
echo "  ${D_}五笔方案覆盖：$(file_exists user/schema_overrides/wubi86.toml)（应为 no）${N}"
ensure_cn_punct

section "[1] 五笔组合上屏：aa + 空格"
reset_pad
tap_keys a a SPACE
check_match "上屏汉字" "$CN" "$(get_pad_text)"

section "[2] 连续两轮组合（候选每轮都要出）"
reset_pad
tap_keys a a SPACE a a SPACE
check_match "两轮各上屏一字" '^[\x{4e00}-\x{9fa5}]{2}$' "$(get_pad_text)"

section "[3] 空缓冲功能键"
reset_pad
tap_key SPACE
check "空缓冲空格出空格" " " "$(get_pad_text)"
tap_key BS
check "退格删除" "" "$(get_pad_text)"

section "[4] 中文标点"
reset_pad
tap_key COMMA
check "中文模式逗号是全角" "，" "$(get_pad_text)"


section "[21b] 长按字母不动抬手出符号；右移选小写"
# 中文模式 h 键的符号是 " → 一次出一对“”（出厂默认开自动配对），光标在两个引号之间：
# 再点逗号（出「，」）应落在引号中间。右移一格是小写 h。
reset_pad
longpress_to h 0
check "长按 h 不动抬手出“”" "“”" "$(get_pad_text)"
tap_key COMMA
check "光标在一对引号之间" "“，”" "$(get_pad_text)"
reset_pad
longpress_to h 25
# 小写 h 是五笔编码（不是直接上屏），空格后出汉字即证明选中的是小写而不是符号 / 大写
tap_key SPACE
check_match "长按 h 右移选小写 h（成码出字）" "$CN" "$(get_pad_text)"

section "[21c] 边缘键 q / p 长按气泡被屏幕夹住，三个选项仍都够得着"
# 气泡选大写 = Shift+小写：中文方案下进临时英文（安卓 v0.5.3 起，config input.temp_english.shift_behavior
# 默认 temp_english），大写字母在编码栏，空格才上屏。安卓脚本的同条断言写于此前（直出大写），已过时
reset_pad
longpress_to q 20
tap_key SPACE
check "长按 q 右移 20dp 选中大写 Q（q 在最左，气泡夹偏；临时英文空格上屏）" "Q" "$(get_pad_text)"
reset_pad
longpress_to q 0
check "长按 q 不动抬手出符号 1" "1" "$(get_pad_text)"
reset_pad
longpress_to q 92
tap_key SPACE
check_match "长按 q 右移到第三格选小写 q（成码出字）" "$CN" "$(get_pad_text)"
reset_pad
longpress_to p -92
tap_key SPACE
check "长按 p 左移到第一格选中大写 P（临时英文空格上屏）" "P" "$(get_pad_text)"
reset_pad
longpress_to p 0
check "长按 p 不动抬手出符号 0" "0" "$(get_pad_text)"
reset_pad
longpress_to p 10
tap_key SPACE
check_match "长按 p 右移 10dp 选小写 p（p 在最右，小写格紧贴屏幕边；成码出字）" "$CN" "$(get_pad_text)"

section "[21d] 单次 Shift 下长按气泡选符号：选完复位，下一字母不再大写"
reset_pad
tap_key SHIFT
longpress_to e 0
tap_keys e SPACE
check_match "符号 3 之后 e 是小写（成码出字），不是大写 E" '^3[\x{4e00}-\x{9fa5}]$' "$(get_pad_text)"

section "[21e] 字母层默认符号（小米输入法）：中文 h“ j” m、，英文 h' j& m/"
reset_pad
swipe_sym m
check "中文 m 上滑是顿号" "、" "$(get_pad_text)"
reset_pad
swipe_sym j
check "中文 j 上滑是单个右引号" "”" "$(get_pad_text)"
reset_pad
swipe_sym h
check "中文 h 上滑自动配对出“”" "“”" "$(get_pad_text)"
tap_key COMMA
check "左引号配对后光标在两引号之间" "“，”" "$(get_pad_text)"
reset_pad
swipe_sym g
check "g 上滑是 %" "%" "$(get_pad_text)"
reset_pad
swipe_sym k
check "k 上滑是 *" "*" "$(get_pad_text)"
reset_pad
tap_keys a a
swipe_sym j
check_match "有编码时 j 上滑：首选上屏再接 ”" '^[\x{4e00}-\x{9fa5}]”$' "$(get_pad_text)"
reset_pad
longpress_to j 0
check "长按 j 不动抬手出 ”" "”" "$(get_pad_text)"
# 英文方案：h 是撇号（不触发配对），j 是 &，m 是 /
reset_pad; tap_key LANG; sleep 3
[[ -n "$(wait_english)" ]] || die "英文方案未就绪"
swipe_sym h
check "英文 h 上滑是撇号且不配对" "'" "$(get_pad_text)"
reset_pad
swipe_sym j
check "英文 j 上滑是 &" "&" "$(get_pad_text)"
reset_pad
swipe_sym m
check "英文 m 上滑是 /" "/" "$(get_pad_text)"
reset_pad; tap_key LANG; sleep 3
[[ -n "$(wait_chinese)" ]] || die "收尾切回中文失败"
reset_pad

ensure_cn_punct

section "[5] 候选点选"
reset_pad
tap_keys a a
tap_candidate 1
check_match "点选第二个候选" "$CN" "$(get_pad_text)"

section "[6] 组合中退格删码"
reset_pad
tap_keys a a BS SPACE
check_match "删一码后上屏" "$CN" "$(get_pad_text)"

section "[7] 系统短语（命令直通车）"
reset_pad
tap_keys u u i d
tap_candidate 0
check_match "短语码可上屏" '.+' "$(get_pad_text)"

section "[8] 条区总高恒定（编码栏出现不顶高键盘）"
# 安卓取 IME 窗口 inset 高度；鸿蒙取 dumpLayout 里键盘根节点（pages/Keyboard）的 top：
# 组合态出现编码栏时窗口总高 / 位置不能变
reset_pad
idle_top="$(panel_top)"
tap_keys a a
composing_top="$(panel_top)"
if [[ -n "$idle_top" && "$idle_top" == "$composing_top" ]]; then
    echo "  ${G}PASS${N}  空闲/组合两态窗口同位 top=${idle_top}px"; PASSED=$((PASSED + 1))
else
    echo "  ${R}FAIL${N}  窗口位置跳变：空闲 top=${idle_top} → 组合 top=${composing_top}"; FAILED=$((FAILED + 1))
fi
tap_keys BS BS

section "[9] 快捷面板往返"
reset_pad
tb_tap 0
panel_back
tap_keys a a SPACE
check_match "返回后键盘可用" "$CN" "$(get_pad_text)"

section "[10] 首键延迟（词库预热）"
# 安卓靠 RustSession 的「阻塞主线程」日志判。鸿蒙核心经 DeferredSession 在 worker 里跑，没有这条日志；
# 改测端到端：冷启动后第一键到上屏的总耗时（含 ssh 往返，只守「不是秒级卡死」）
t0=$SECONDS
reset_pad
tap_keys a a SPACE
got="$(wait_pad_match "$CN")"
dt=$(( SECONDS - t0 ))
if printf '%s' "$got" | grep -qP "$CN" && (( dt < 15 )); then
    echo "  ${G}PASS${N}  首次打字到上屏 ${dt}s（含 reset 与 ssh 往返）"; PASSED=$((PASSED + 1))
else
    echo "  ${R}FAIL${N}  首次打字到上屏 ${dt}s '$got'"; FAILED=$((FAILED + 1))
fi

section "[11] 中英切换键"
reset_pad
tap_key LANG
sleep 3
tap_keys h i SPACE
check "英文空格上屏原文 + 自动空格" "hi " "$(get_pad_text)"
tap_key PERIOD
check "英文句点吃掉自动空格" "hi. " "$(get_pad_text)"
# 物理键盘与软键共用宿主侧处理：英文空格上屏后同样自动补空格
key_event $PHY_H; key_event $PHY_I; key_event $PHY_SPACE
check_match "物理键盘：英文空格上屏也自动补空格" '^hi\. [Hh]i $' "$(wait_pad_match '^hi\. [Hh]i $')"
tap_key LANG
sleep 3
reset_pad
tap_keys a a SPACE
back_to_cn="$(get_pad_text)"
check_match "切回中文出汉字" "$CN" "$back_to_cn"
if ! printf '%s' "$back_to_cn" | grep -qP "$CN"; then
    echo "  ${Y}切回失败，强制再切一次以免污染下次运行${N}"
    reset_pad; tap_key LANG; sleep 3
fi

skip_section "[12] 快速点击的按下反馈" "安卓靠 KeyboardView 绘制帧自检日志（WindKeyboard「一帧未绘制」）；鸿蒙键盘是 ArkUI Canvas，按下态随触摸事件立即重绘，没有对应的帧自检日志"

section "[13] 候选栏滚动后可选中第 10 个以后的候选"
near=()
for ((i = 0; i < 3; i++)); do
    reset_pad; tap_key a; dsleep 0.5
    tap_candidate "$i"
    near+=("$(get_pad_text)")
done
reset_pad; tap_key a; dsleep 0.5
for ((i = 0; i < 2; i++)); do
    swipe_xy $(( W * 75 / 100 )) "$BARY" 60 "$BARY" 3000 0.7
done
tap_xy $(( W * 4 / 10 )) "$BARY" 0.7
far="$(get_pad_text)"
check_match "滚动后点选出汉字" "$CN_PLUS" "$far"
in_near=0
for t in "${near[@]}"; do [[ -n "$far" && "$t" == "$far" ]] && in_near=1; done
if (( in_near )); then
    echo "  ${R}FAIL${N}  滚动后选到的仍是首屏候选 '$far'"; FAILED=$((FAILED + 1))
elif [[ -n "$far" ]]; then
    echo "  ${G}PASS${N}  选到的是首屏之外的候选 => '$far'（首屏为 $(IFS=/; echo "${near[*]}")）"; PASSED=$((PASSED + 1))
fi

section "[15] 收起键盘后组合态不残留"
reset_pad
tap_keys a a
hd "uitest uiInput keyEvent Back" >/dev/null     # 收键盘（不失焦）
sleep 1
tap_edit
sleep 1
tap_key SPACE
check "收键盘后空格不上屏旧码的字" " " "$(get_pad_text)"

section "[16] 点编辑框移动光标后组合态不残留"
# 鸿蒙没有「点输入框」回调，只认光标位置变化（onUpdateSelection）：点在原位（光标不动）不算，所以先上屏一字，
# 再打 aa，点输入框最左端把光标挪到字前，空格应出空格而不是 aa 的字
reset_pad
tap_keys a a SPACE
tap_keys a a
tap_xy 60 "$(( WY[multi] - 40 ))" 0.8
tap_key SPACE
check_match "点编辑框挪光标后空格不上屏旧码的字" '^ [\x{4e00}-\x{9fa5}]$' "$(get_pad_text)"

section "[17] 编辑面板：选择 + 方向键 + 剪切"
reset_pad
tap_keys a a SPACE a a SPACE a a SPACE
before="$(get_pad_text)"
settle_bar
tb_tap 0                 # 快捷面板入口
quick_cell 2 0           # 文本编辑（第 3 行第 1 格）
edit_cell 1 1            # 选择
edit_cell 1 0            # ←
edit_cell 1 0            # ←
edit_cell 0 2            # 剪切
after="$(get_pad_text)"
panel_back
sleep 1
if printf '%s' "$before" | grep -qP '^[\x{4e00}-\x{9fa5}]{3}$'; then
    check "选中末两字后剪切只剩一字" "${before:0:1}" "$after"
else
    echo "  ${R}FAIL${N}  前置三字未上屏：'$before'"; FAILED=$((FAILED + 1))
fi

section "[18] 有编码时滑退格清编码，不动正文"
reset_pad
tap_keys a a SPACE a a
swipe_xy "${KX[BS]}" "${KY[BS]}" $(( KX[BS] - W / 3 )) "${KY[BS]}" 1500 0.6
tap_key SPACE
check_match "正文保留一字且编码已清" '^[\x{4e00}-\x{9fa5}] $' "$(get_pad_text)"

section "[19] 有编码时回车上屏编码原文"
reset_pad
tap_keys a a ENTER
check "回车上屏编码原文" "aa" "$(get_pad_text)"

section "[20] 第 2 行缩进的半键空白归最近的键"
reset_pad
row2_y=$(( KBBOTTOM - ROWPX * 5 / 2 ))
tap_xy 8 "$row2_y" 0.4; tap_xy 8 "$row2_y" 0.4
tap_key SPACE
check_match "左侧空白两次 = aa 出字" "$CN" "$(get_pad_text)"

section "[21] 长按字母出大写"
reset_pad
longpress_to e -25
# 同 [21c]：大写进临时英文，空格上屏
tap_key SPACE
check "长按 e 左移选中 E（临时英文空格上屏）" "E" "$(get_pad_text)"

section "[22] 有编码时切中英先上屏字母原文"
reset_pad
tap_keys a a LANG
sleep 3
check "切英文前编码原文上屏" "aa" "$(get_pad_text)"
tap_key LANG; sleep 3
reset_pad
tap_keys a a SPACE
check_match "切回中文出汉字" "$CN" "$(get_pad_text)"

section "[23] 123 层：中文模式下的半角句点与中文句号"
reset_pad
full123
tap_cell 0 "${SYM_W[0]}" 0; tap_cell 2 "${SYM_W[2]}" 6; tap_cell 0 "${SYM_W[0]}" 1; tap_cell 2 "${SYM_W[2]}" 1
check "1 . 2 。" "1.2。" "$(get_pad_text)"
leave123
tap_keys a a SPACE
check_match "← 回到字母层继续打中文" '^1\.2。[\x{4e00}-\x{9fa5}]$' "$(get_pad_text)"

section "[24] 九宫格数字键盘"
reset_pad
tap_key SYM; tap_cell 2 "${SYM_W[2]}" 0
tap_cell 0 "$NUM_W" 1; tap_cell 0 "$NUM_W" 2; tap_cell 3 "$NUM_W" 3; tap_cell 1 "$NUM_W" 2
side_x="$(awk -v W="$W" 'BEGIN{ printf "%d", W / 6.2 / 2 }')"
side_y="$(awk -v top="$KBTOP" -v rp="$ROWPX" 'BEGIN{ printf "%d", top + 0.75 * rp * 2.5 }')"
tap_xy "$side_x" "$side_y" 0.4
tap_cell 0 "$NUM_W" 3
check "12.5*3" "12.5*3" "$(get_pad_text)"
tap_cell 3 "$NUM_W" 1; tap_cell 3 "${SYM_W[3]}" 1
# 数字框直接调起九宫格：「数字」框，按九宫格坐标打 5 0
use_field number
reset_pad number
sleep 1
tap_cell 1 "$NUM_W" 2; tap_cell 3 "$NUM_W" 2
check "数字框直接是九宫格" "50" "$(get_pad_text)"
use_field multi
reset_pad

section "[25] 分类符号页：锁定后选符号上屏并停在本页、退格、返回"
# 最近用过的存在输入法进程的偏好里，shell 读不到也删不掉：用例里「常用」第一行是出厂固定的 ， 。 ？ ！ 、 …，不受影响
reset_pad
tap_keys a a
full123; tap_cell 3 "${SYM_W[3]}" 0; sleep 0.6
tap_xy "$SYM_LOCK_X" "$SYM_BOTTOM_Y" 0.4
sym_cell 0 0; sym_cell 0 1
check_match "首选 + ，。（锁定后点完停在本页）" '^[\x{4e00}-\x{9fa5}]，。$' "$(get_pad_text)"
tap_xy "$SYM_BS_X" "$SYM_BOTTOM_Y" 0.4
check_match "符号页退格" '^[\x{4e00}-\x{9fa5}]，$' "$(get_pad_text)"
tap_xy "$SYM_LOCK_X" "$SYM_BOTTOM_Y" 0.4
tap_xy "$SYM_BACK_X" "$SYM_BOTTOM_Y" 0.6
tap_cell 0 "${SYM_W[0]}" 0
check_match "← 回到 123 层" '^[\x{4e00}-\x{9fa5}]，1$' "$(get_pad_text)"
leave123

section "[26] 符号页：最近用过的放条区（重启后保留），常用格子不重复；点条区的符号也自动退回"
restart_pad
reset_pad
full123; tap_cell 3 "${SYM_W[3]}" 0; sleep 0.8
# 条区候选行读不到节点（Canvas 自绘）：直接点条区第一项，上屏的应是最近点的「。」
tap_xy 90 "$BARY" 0.6
check "点条区的「。」上屏（最近用过的在条区，重启后保留）" "。" "$(get_pad_text)"
tap_cell 3 "${SYM_W[3]}" 0; sleep 0.6
sym_cell 0 0
check "常用第一格仍是固定的「，」" "。，" "$(get_pad_text)"
leave123

section "[27] 英文补全：点候选上屏补全词并自动加空格"
reset_pad
tap_key LANG; sleep 3
tap_keys b e a u
tap_xy $(( W / 2 )) "$BARY" 0.6
check_match "点补全词上屏" '^[Bb]eau[a-z]+ $' "$(get_pad_text)"

section "[28] 英文句首自动大写"
# 句子框：安卓 TYPE_TEXT_FLAG_CAP_SENTENCES；鸿蒙宿主框设 autoCapitalizationMode(SENTENCES)（API 20），
# 输入法经 EditorAttribute.capitalizeMode 拿到。依赖 [27] 已切到英文
use_field sentence
reset_pad sentence
sleep 1
[[ -n "$(wait_english)" ]] || die "英文方案未就绪"
tap_keys h i SPACE PERIOD h SPACE
check "句首大写 + 句点后下一句又大写" "Hi. H " "$(get_pad_text)"
use_field multi
reset_pad
[[ -n "$(wait_english)" ]] || die "英文方案未就绪"
reset_pad; tap_key LANG; sleep 3
[[ -n "$(wait_chinese)" ]] || die "收尾切回中文失败"

skip_section "[29] 密码框不自动大写、不补全" "平台差异：鸿蒙密码框（InputType.Password）由系统安全键盘接管，第三方输入法收不到 inputStart（实测 hilog 只有 com.huawei.hmos.inputmethod），直输路径无从测"

section "[31] 上屏后联想：学会「我们 → 一直」后点联想首位"
reset_pad
tap_keys t r w u SPACE g g f h SPACE t r w u SPACE g g f h SPACE t r w u SPACE
sleep 0.5
tap_candidate 0
check_match "联想首位整词上屏" '我们一直我们一直我们一直$' "$(get_pad_text)"

section "[32] 联想态按空格出空格"
reset_pad
tap_keys a a SPACE; dsleep 0.4
tap_key SPACE
check_match "联想态空格出空格" '^[\x{4e00}-\x{9fa5}] $' "$(get_pad_text)"

section "[33] 联想态按退格直接删字、回车直接换行（移动端不让联想拦正事）"
reset_pad
tap_keys a a SPACE; dsleep 0.4
tap_key BS
check "一下退格就删掉刚上屏的字" "" "$(get_pad_text)"
reset_pad
tap_keys a a SPACE; dsleep 0.4
tap_key ENTER
tap_keys a a SPACE; dsleep 0.4
check "一下回车就换行" $'式\n式' "$(get_pad_text)"

section "[33b] 英文下数字进编码栏（mp3、win10），中文下仍是首选上屏 + 数字"
reset_pad; tap_key LANG; sleep 3
tap_keys h e l
full123; tap_cell 0 "${SYM_W[0]}" 0; leave123
check "数字没有顶屏" "" "$(get_pad_text)"
tap_key SPACE; dsleep 0.4
check "空格上屏 hel1" "hel1 " "$(get_pad_text)"
tap_key LANG; sleep 3
reset_pad
tap_keys a a
full123; tap_cell 0 "${SYM_W[0]}" 0
check_match "中文：首选上屏再出数字" '^[\x{4e00}-\x{9fa5}]1$' "$(get_pad_text)"
leave123

section "[34] 收起键盘后联想不残留"
reset_pad
tap_keys a a SPACE; dsleep 0.4
hd "uitest uiInput keyEvent Back" >/dev/null; sleep 1
tap_edit; sleep 1.2
full123; tap_cell 0 "${SYM_W[0]}" 0; leave123
check_match "收起后数字原样上屏" '^[\x{4e00}-\x{9fa5}]1$' "$(get_pad_text)"

section "[37] 逗号、句号各占一键；五笔 emoj 出表情"
ensure_cn_punct
reset_pad
tap_keys COMMA PERIOD
check "逗号键与句号键" "，。" "$(get_pad_text)"
reset_pad
tap_keys e m o j SPACE
check "emoj 上屏表情" "😂" "$(get_pad_text)"

section "[45] 软键盘数字不选候选、工具栏常驻按钮"
reset_pad
tap_keys a a
swipe_sym q
check_match "上滑数字：首选 + 数字" '^[\x{4e00}-\x{9fa5}]1$' "$(get_pad_text)"
# 工具栏的「文本编辑」直达编辑面板：用功能验证——选中全部再点面板的删除格，输入框清空
reset_pad
tap_keys a a SPACE
settle_bar
tb_tap 4
edit_cell 0 0     # 全选
edit_cell 2 3     # 删除
check "工具栏「文本编辑」直达编辑面板（全选 + 删除生效）" "" "$(get_pad_text)"
panel_back
reset_pad

section "[48] 退格上滑正上方删光标前，编辑面板撤销找回、重做再删"
reset_pad
tap_keys a a SPACE a a SPACE
settle_bar
before="$(get_pad_text)"
swipe_xy "${KX[BS]}" "${KY[BS]}" "${KX[BS]}" $(( KY[BS] - ROWPX * 2 )) 800 0.6
check "退格上滑删光标前（光标在末尾 = 全删）" "" "$(get_pad_text)"
# 编辑面板撤销 / 重做：平台差异。安卓发 Ctrl+Z / Ctrl+Shift+Z；鸿蒙 InputClient 不能向宿主发按键，
# ExtendAction 只有全选 / 剪切 / 复制 / 粘贴（实测硬发 1、2 宿主无反应），按钮只提示「此输入框不支持撤销」（见 [99]）
echo "  ${C}SKIP${N}  撤销找回 / 重做再删：鸿蒙输入法无撤销通道（ExtendAction 无 UNDO/REDO），before='$before'"
SKIPPED=$((SKIPPED + 1))
reset_pad

section "[48a] 退格上滑正上方：只删光标前，光标后的内容保留"
three_chars_cursor_mid
check "光标在第 3 字前" "3" "${#pad3}"
bs_gesture "0,-60"
check "只剩光标后的第 3 字" "${pad3:2:1}" "$(get_pad_text)"
reset_pad

section "[48b] 退格上滑后左移：清空整个输入框"
three_chars_cursor_mid
bs_gesture "-45,-60"
check "上滑 + 左移 = 全清（含光标后）（单段斜滑近似）" "" "$(get_pad_text)"
reset_pad

section "[48c] 退格上滑未过阈值抬手 = 反悔，不删"
three_chars_cursor_mid
bs_gesture "0,-22"
check "未过阈值不删" "$pad3" "$(get_pad_text)"
reset_pad

skip_section "[48d] 左滑扩选后滑回起点，不抬手一气呵成上滑删光标前" "做不出：uitest 只有单段直线手势；uinput 没有触摸屏选项（-K 键盘 / -M 鼠标 / -P 触控板 / -S 手写笔），手写笔的 -m 每段都是自成一次的「按下 → 移动 → 抬起」（实测路径 (0,0)→(-40,0)→(0,0) 抬手，第一段就已经把选区删了，得到「式」而不是不删），-d / -u 又只能在同一条命令里与 -m 同用、不能把几段 -m 串成不抬手的一次触摸"

section "[48e] 左滑扩选抬手删选区；符号页退格同样支持上滑"
three_chars_cursor_mid
bs_gesture "-20,0"
check_match "左滑扩选抬手：删掉光标前的字，光标后保留" '^式{1,2}$' "$(get_pad_text)"
reset_pad
tap_keys a a SPACE a a SPACE
tap_edit; dsleep 0.8
key_event $PHY_LEFT; dsleep 0.3
pad2="$(get_pad_text)"
full123; tap_cell 3 "${SYM_W[3]}" 0; sleep 0.6
swipe_xy "$SYM_BS_X" "$SYM_BOTTOM_Y" "$SYM_BS_X" $(( SYM_BOTTOM_Y - ROWPX * 2 )) 800 0.6
check "符号页退格上滑：只删光标前" "${pad2:1:1}" "$(get_pad_text)"
reset_pad

source "$ROOT/scripts/emu-cases/backspace-undo.sh"
source "$ROOT/scripts/emu-cases/config-cases.sh"
source "$ROOT/scripts/emu-cases/panel-cases.sh"
source "$ROOT/scripts/emu-cases/quick-input.sh"
source "$ROOT/scripts/emu-cases/toolbar-edit.sh"
source "$ROOT/scripts/emu-cases/schema-settings.sh"
source "$ROOT/scripts/emu-cases/schema-import.sh"
source "$ROOT/scripts/emu-cases/settings-pages.sh"
source "$ROOT/scripts/emu-cases/keyboard-select.sh"
source "$ROOT/scripts/emu-cases/misc.sh"
source "$ROOT/scripts/emu-cases/touch-proximity.sh"
source "$ROOT/scripts/emu-cases/keyboard-notice.sh"
source "$ROOT/scripts/emu-cases/ime-switch.sh"
source "$ROOT/scripts/emu-cases/cursor-assoc.sh"

# ── 收尾（[14] 放最后）──
section "[14] 跑完不改变活跃方案"
reset_pad
tap_keys a a SPACE
check_match "收尾仍是中文方案（五笔 aa 出汉字）" "$CN" "$(get_pad_text)"
reset_pad
# 删掉测试配置（出厂默认回来：九宫先、候选带编码灰字）。别的任务留下的残留（数字键盘符号「§」、皮肤偏好）一并清掉：
# 先把残留打出来留证，再删 keyboard.toml 与 skin_prefs.toml，最后读回确认
echo "  ${D_}收尾前：keyboard.toml = $(read_file mobile/keyboard.toml | tr '\n' ' ' | cut -c1-160)；skin_prefs.toml = $(read_file mobile/skin_prefs.toml | tr '\n' ' ' | cut -c1-120)${N}"
run_cmd "kbdel,fdel:mobile/skin_prefs.toml" 40
check "收尾：键盘配置与皮肤偏好已清回出厂（读回为空）" "|" "$(read_file mobile/keyboard.toml)|$(read_file mobile/skin_prefs.toml)"

section_end
echo
if (( FAILED == 0 )); then echo "${G}全部通过${N}（PASS $PASSED，SKIP $SKIPPED）"; else echo "${R}失败 $FAILED 项${N}（PASS $PASSED，SKIP $SKIPPED）"; fi
printf '%s\n' "${SECTION_TIMES[@]}" | sort -rn | head -5 | sed 's/^/  最慢: /'
exit $(( FAILED > 0 ))
