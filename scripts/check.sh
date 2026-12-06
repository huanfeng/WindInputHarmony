#!/usr/bin/env bash
# 一键自检：host 纯逻辑单测（vitest）+ ArkTS 编译（hvigor assembleHap，严格模式检查）。
#
#   scripts/check.sh          两项都跑
#   scripts/check.sh test     只跑 vitest
#   scripts/check.sh arkts    只跑 hvigor
#
# hvigor 在同一工程目录里不能并发（共享 build/ 与 .hvigor/），多个会话同时跑时用 flock 排队。
# Rust 侧另跑：cd rust && cargo test -p wind-harmony
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLT="${HARMONY_CLT_HOME:-$HOME/opt/command-line-tools}"
what="${1:-all}"

run_test() {
  (cd "$ROOT/tests/host" && { [[ -d node_modules ]] || pnpm install --frozen-lockfile; } && pnpm test)
}

run_arkts() {
  export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-$CLT/sdk}"
  export PATH="$CLT/bin:$PATH"
  local log
  log="$(mktemp)"
  # 同一工程目录串行化
  exec 9>"$ROOT/.hvigor-build.lock"
  flock 9
  if (cd "$ROOT" && hvigorw assembleHap --mode module -p module=entry@default -p product=default --no-daemon) \
      >"$log" 2>&1; then
    sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E 'BUILD SUCCESSFUL' || true
  else
    sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E 'ERROR|Error Message|At File' | head -60
    rm -f "$log"
    return 1
  fi
  rm -f "$log"
}

case "$what" in
  test) run_test ;;
  arkts) run_arkts ;;
  all) run_test && run_arkts ;;
  *) echo "用法: $0 [all|test|arkts]" >&2; exit 2 ;;
esac
