#!/usr/bin/env bash
# 用 SDK 自带的 OpenHarmony 调试密钥给 HAP 签名（不需要华为账号），产物 signed.hap。
#
# 这是 OpenHarmony 公开的测试密钥（口令 123456 印在官方文档里），**只能用于本机调试**，
# 发布或给别人装都必须换成 AGC 签发的证书（放 signing/，在 build-profile.json5 里配置）。
#
# 用法：scripts/sign-debug.sh [unsigned.hap] [out.hap]
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
clt="${HARMONY_CLT_HOME:-$HOME/opt/command-line-tools}"
lib="$clt/sdk/default/openharmony/toolchains/lib"
java_bin="${JAVA_HOME:+$JAVA_HOME/bin/}java"
in="${1:-$root/entry/build/default/outputs/default/entry-default-unsigned.hap}"
out="${2:-$root/entry/build/default/outputs/default/entry-default-signed.hap}"
work="$root/signing/debug"
pass=123456
bundle="$(python3 -c "import json,re,sys;t=open(sys.argv[1]).read();print(re.search(r'\"bundleName\":\s*\"([^\"]+)\"',t).group(1))" "$root/AppScope/app.json5")"

[[ -f "$in" ]] || { echo "找不到 $in（先 hvigorw assembleHap）" >&2; exit 1; }
mkdir -p "$work"

# 1. 证书链：应用证书 + 应用 CA + 根 CA（p12 里都有，按主题挑出来拼成 PEM 链）
openssl pkcs12 -in "$lib/OpenHarmony.p12" -nokeys -passin pass:$pass -legacy 2>/dev/null > "$work/all.pem" \
    || openssl pkcs12 -in "$lib/OpenHarmony.p12" -nokeys -passin pass:$pass > "$work/all.pem"
# 链首用 profile 模板里的 development-certificate：p12 里同名条目的证书是自签的，CA 签发的那张只在模板里
python3 - "$work/all.pem" "$work/app-chain.cer" "$lib/UnsgnedDebugProfileTemplate.json" <<'PY'
import json, re, sys, subprocess
leaf = json.load(open(sys.argv[3]))['bundle-info']['development-certificate']
pems = re.findall(r'-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----\n?', open(sys.argv[1]).read(), re.S)
def subject(p):
    return subprocess.run(['openssl', 'x509', '-noout', '-subject'], input=p, capture_output=True, text=True).stdout
order = ['OpenHarmony Application CA', 'OpenHarmony Application Root CA']
chain = [leaf if leaf.endswith('\n') else leaf + '\n']
for name in order:
    for p in pems:
        if re.search(r'CN\s*=\s*' + re.escape(name) + r'\s*$', subject(p).strip()):
            chain.append(p if p.endswith('\n') else p + '\n')
            break
    else:
        sys.exit('证书链缺少 ' + name)
open(sys.argv[2], 'w').write(''.join(chain))
PY

# 2. Profile：模板换成本应用的包名、拉长有效期、去掉设备白名单、加数据共享组
python3 - "$lib/UnsgnedDebugProfileTemplate.json" "$work/profile.json" "$bundle" <<'PY'
import json, sys, time, uuid
d = json.load(open(sys.argv[1]))
d['uuid'] = str(uuid.uuid4())
d['validity'] = {'not-before': int(time.time()) - 86400, 'not-after': int(time.time()) + 365 * 86400}
d['bundle-info']['bundle-name'] = sys.argv[3]
d.pop('debug-info', None)
# 设置 App 与输入法扩展的共享目录（module.json5 extensionAbilities.dataGroupIds，见 docs/ipc.md「大文件」）
d['bundle-info']['data-group-ids'] = ['group.1516753898738609188']
# 受限权限要在 profile 的 acls 里列出才能声明
d['acls'] = {'allowed-acls': ['ohos.permission.READ_PASTEBOARD']}
json.dump(d, open(sys.argv[2], 'w'), indent=2)
PY
"$java_bin" -jar "$lib/hap-sign-tool.jar" sign-profile -mode localSign \
    -keyAlias "openharmony application profile debug" -keyPwd $pass \
    -keystoreFile "$lib/OpenHarmony.p12" -keystorePwd $pass \
    -profileCertFile "$lib/OpenHarmonyProfileDebug.pem" -signAlg SHA256withECDSA \
    -inFile "$work/profile.json" -outFile "$work/profile.p7b"

# 3. 签 HAP
"$java_bin" -jar "$lib/hap-sign-tool.jar" sign-app -mode localSign \
    -keyAlias "openharmony application release" -keyPwd $pass \
    -keystoreFile "$lib/OpenHarmony.p12" -keystorePwd $pass \
    -appCertFile "$work/app-chain.cer" -profileFile "$work/profile.p7b" -signAlg SHA256withECDSA \
    -inFile "$in" -outFile "$out" -signCode 1
echo "OK: $out"
