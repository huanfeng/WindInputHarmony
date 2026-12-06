#!/usr/bin/env bash
# 独占模拟器跑一段命令：多个会话 / 子任务共用一台模拟器时，装包、点击、截屏要成段串行，
# 否则 A 装的包被 B 覆盖、A 点到的是 B 的界面。
#
#   scripts/emu-lock.sh bash -c 'scripts/hdc.sh install && scripts/hdc.sh shell "..." && scripts/hdc.sh shot /tmp/x.jpeg'
#
# 锁文件在 /tmp（与仓库无关，跨工作树也互斥）。默认最多等 30 分钟。
set -euo pipefail
exec 8>/tmp/wind-harmony-emulator.lock
flock -w "${WIND_EMU_LOCK_WAIT:-1800}" 8
"$@"
