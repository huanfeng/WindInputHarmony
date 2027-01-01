#!/usr/bin/env bash
# 出厂数据同步：安卓仓 app/src/main/assets/{data,licenses/*.txt} → entry/src/main/resources/rawfile/
# 并生成拷出清单 rawfile/data_manifest.txt（首行 `# <内容指纹>`，其后每行一个相对 data/ 的路径）。
#
# 为什么从安卓仓取：手机两端的出厂数据（方案、词库、键盘布局、皮肤、设置清单）是同一份，
# 安卓仓已按「词库 yaml 原文、GPL 逐字分发」整理好。两份各自维护迟早漂移，所以只许单向同步，
# 不要在本仓直接改 rawfile/data——改安卓仓再跑本脚本。
#
# 用法：scripts/sync-data.sh [安卓仓路径]   缺省 ../WindInputAndroid
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
android="${1:-$root/../WindInputAndroid}"
src="$android/app/src/main/assets"
dst="$root/entry/src/main/resources/rawfile"

[[ -d "$src/data" ]] || { echo "找不到 $src/data（安卓仓不在隔壁？）" >&2; exit 1; }

# 只拷安卓仓**已跟踪**的文件：工作区里的本机杂物（会话状态目录等）不能随包发出去。
# data 整树先删再拷：安卓仓删掉的文件这里也得消失，否则会被拷到设备上当成已装方案。
# licenses 只同步许可证全文：notices.toml 与 rust-crates.txt 两端链接的库不同，本仓各自维护
# （后者由 scripts/gen-rust-licenses.sh 生成），不能被安卓的覆盖。
rm -rf "$dst/data"
mkdir -p "$dst/licenses"
git -C "$src" ls-files -z -- data | rsync -a --from0 --files-from=- "$src/" "$dst/"
find "$dst/licenses" -name '*.txt' ! -name rust-crates.txt -delete
git -C "$src" ls-files -z -- 'licenses/*.txt' ':!licenses/rust-crates.txt' \
    | rsync -a --from0 --files-from=- "$src/" "$dst/"

# 清单按路径排序，指纹 = 全部文件「路径 + 内容」的 sha256：任何文件增删改都会变
cd "$dst/data"
files="$(find . -type f | sed 's|^\./||' | LC_ALL=C sort)"
fp="$(printf '%s\n' "$files" | while IFS= read -r f; do printf '%s\0' "$f"; cat "$f"; done | sha256sum | cut -c1-16)"
{ echo "# $fp"; printf '%s\n' "$files"; } > "$dst/data_manifest.txt"

echo "OK: $(printf '%s\n' "$files" | wc -l) 个文件，指纹 $fp，安卓仓 $(git -C "$android" rev-parse --short HEAD)"
