#!/usr/bin/env bash
# hdc 包装：本机直连，或经 ssh 调 Windows 机上 DevEco Studio 的 hdc（模拟器跑在那边时）。
#
#   WIND_HDC_SSH=user@host   经 ssh 走远端 hdc（远端是 cmd shell）；不设则用本机 hdc
#   WIND_HDC_TARGET=...      设备号，默认 127.0.0.1:5555（DevEco 模拟器）
#
# 子命令（其余参数原样转给 hdc）：
#   scripts/hdc.sh install [hap]   装包（默认装 entry-default-signed.hap），并启用 + 切到清风
#   scripts/hdc.sh shot <out.jpeg> 截屏到本机
#   scripts/hdc.sh shell "<cmd>"   等同 hdc shell
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="${WIND_HDC_TARGET:-127.0.0.1:5555}"
REMOTE_HDC='C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe'
REMOTE_TMP='C:\tmp\wind'
BUNDLE=com.windinput.ime

hdc() {
  if [[ -n "${WIND_HDC_SSH:-}" ]]; then
    local args="" a
    for a in "$@"; do args+=" \"$a\""; done
    ssh "$WIND_HDC_SSH" "\"$REMOTE_HDC\" -t $TARGET$args"
  else
    command hdc -t "$TARGET" "$@"
  fi
}

# 本机文件 → 设备可见路径（远端模式先 scp 到 Windows 机）
stage() {
  local src="$1" name
  name="$(basename "$src")"
  if [[ -n "${WIND_HDC_SSH:-}" ]]; then
    ssh "$WIND_HDC_SSH" "if not exist $REMOTE_TMP mkdir $REMOTE_TMP" >/dev/null
    scp -q "$src" "$WIND_HDC_SSH:${REMOTE_TMP//\\//}/$name"
    echo "$REMOTE_TMP\\$name"
  else
    echo "$src"
  fi
}

case "${1:-}" in
  install)
    hap="${2:-$ROOT/entry/build/default/outputs/default/entry-default-signed.hap}"
    hdc install -r "$(stage "$hap")"
    hdc shell "ime -e $BUNDLE -f"
    # 已是当前输入法时 -s 报错，不算失败
    hdc shell "ime -s $BUNDLE" || true
    hdc shell "ime -g"
    ;;
  shot)
    out="${2:?用法: hdc.sh shot <out.jpeg>}"
    hdc shell "snapshot_display -f /data/local/tmp/wind_shot.jpeg" >/dev/null
    if [[ -n "${WIND_HDC_SSH:-}" ]]; then
      hdc file recv /data/local/tmp/wind_shot.jpeg "$REMOTE_TMP\\wind_shot.jpeg" >/dev/null
      scp -q "$WIND_HDC_SSH:${REMOTE_TMP//\\//}/wind_shot.jpeg" "$out"
    else
      hdc file recv /data/local/tmp/wind_shot.jpeg "$out" >/dev/null
    fi
    ;;
  *)
    hdc "$@"
    ;;
esac
