#!/usr/bin/env bash
# 用 AGC 发布证书给 release 包签名，产出可上传应用市场的 .app（以及同签名的 HAP）。
#
# 签名材料放本机 signing/release/（不进仓库）：
#   windinput-release.p12   密钥库（别名 windinput-release）
#   windinput-release.cer   AGC 签发的发布证书
#   windinput-release.p7b   AGC 的发布 Profile
# 密钥库口令取环境变量 HARMONY_SIGN_PASS，没设就在终端询问。
#
# 用法：
#   hvigorw assembleApp -p product=default -p buildMode=release   # 先打未签名 .app
#   scripts/sign-release.sh [unsigned.app]
# 产物：build/outputs/default/WindInputHarmony-<版本>.app 与 entry-<版本>-release-signed.hap
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
clt="${HARMONY_CLT_HOME:-$HOME/opt/command-line-tools}"
lib="$clt/sdk/default/openharmony/toolchains/lib"
java_bin="${JAVA_HOME:+$JAVA_HOME/bin/}java"
sig="$root/signing/release"
in="${1:-$root/build/outputs/default/WindInputHarmony-default-unsigned.app}"
out_dir="$root/build/outputs/default"

for f in windinput-release.p12 windinput-release.cer windinput-release.p7b; do
    [[ -f "$sig/$f" ]] || { echo "缺少 $sig/$f" >&2; exit 1; }
done
[[ -f "$in" ]] || { echo "找不到 $in（先 hvigorw assembleApp -p buildMode=release）" >&2; exit 1; }

pw="${HARMONY_SIGN_PASS:-}"
if [[ -z "$pw" ]]; then
    read -r -s -p "密钥库口令：" pw; echo >&2
fi
version="$(python3 -c "import re,sys;t=open(sys.argv[1]).read();print(re.search(r'\"versionName\":\s*\"([^\"]+)\"',t).group(1))" "$root/AppScope/app.json5")"
[[ "$version" =~ ^[0-9]+(\.[0-9]+)+$ ]] || { echo "版本名 $version 不合要求：应用市场只收数字与点（如 0.6.0）" >&2; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

sign() { # sign <in> <out>
    "$java_bin" -jar "$lib/hap-sign-tool.jar" sign-app \
        -keyAlias windinput-release -keyPwd "$pw" \
        -appCertFile "$sig/windinput-release.cer" -profileFile "$sig/windinput-release.p7b" \
        -inFile "$1" -outFile "$2" -signAlg SHA256withECDSA \
        -keystoreFile "$sig/windinput-release.p12" -keystorePwd "$pw" \
        -mode localSign -signCode 1 -compatibleVersion 12 >"$work/sign.log" 2>&1 \
        || { cat "$work/sign.log" >&2; exit 1; }
}

# 1. 拆开未签名 .app，逐个签里面的 HAP
mkdir -p "$work/in" "$work/signed"
(cd "$work/in" && unzip -q "$in")
haps=()
for h in "$work/in"/*.hap; do
    sign "$h" "$work/signed/$(basename "$h")"
    haps+=("$work/signed/$(basename "$h")")
done

# 2. 用签好的 HAP 重新打 .app（pack.info、pac.json 沿用构建产物），再给 .app 本身签名
packed="$work/packed.app"
pac=""; [[ -f "$work/in/pac.json" ]] && pac="$work/in/pac.json"  # 构建带出的隐私声明，原样带回
"$java_bin" -jar "$lib/app_packing_tool.jar" --mode app \
    --hap-path "$(IFS=,; echo "${haps[*]}")" \
    --pack-info-path "$work/in/pack.info" \
    ${pac:+--pac-json-path "$pac"} \
    --out-path "$packed" --force true >"$work/pack.log" 2>&1 \
    || { cat "$work/pack.log" >&2; exit 1; }
app_out="$out_dir/WindInputHarmony-$version.app"
sign "$packed" "$app_out"

cp "${haps[0]}" "$out_dir/entry-$version-release-signed.hap"
echo "OK: $app_out"
echo "OK: $out_dir/entry-$version-release-signed.hap"
