#!/usr/bin/env bash
# 交叉编译 Rust 绑定层 libwind_harmony.so → entry/libs/<abi>/
#
# 前置：rustup target add aarch64-unknown-linux-ohos x86_64-unknown-linux-ohos
#       HarmonyOS Command Line Tools（或 OpenHarmony SDK）里的 native 工具链
# 用法：scripts/build-rust.sh [release|debug] [abi…]   abi ∈ arm64-v8a x86_64，缺省两个都编
#
# 编译对象是本仓 rust/wind-harmony，经 wind-mobile 门面 path 依赖主仓——两仓必须并列存放。
set -euo pipefail

profile="${1:-release}"
case "$profile" in
    release|debug) ;;
    *) echo "用法: $0 [release|debug] [abi…]" >&2; exit 2 ;;
esac
shift || true
abis=("$@")
[[ ${#abis[@]} -gt 0 ]] || abis=(arm64-v8a x86_64)

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
rust_dir="$root/rust"
target_dir="${CARGO_TARGET_DIR:-$rust_dir/target}"
libs_dir="$root/entry/libs"

# OHOS_NDK_HOME = 含 native/ 的目录（napi-build-ohos 也读这个变量）。
# 默认找 command-line-tools 的 SDK；写死版本号会在 SDK 升级后静默失败，所以只认目录形状。
if [[ -z "${OHOS_NDK_HOME:-}" ]]; then
    for cand in \
        "${HARMONY_CLT_HOME:-$HOME/opt/command-line-tools}/sdk/default/openharmony" \
        "$HOME/opt/ohos-sdk/linux"; do
        [[ -x "$cand/native/llvm/bin/clang" ]] && { OHOS_NDK_HOME="$cand"; break; }
    done
fi
[[ -n "${OHOS_NDK_HOME:-}" && -x "$OHOS_NDK_HOME/native/llvm/bin/clang" ]] || {
    echo "找不到鸿蒙 native 工具链：设 OHOS_NDK_HOME（含 native/llvm/bin/clang 的目录）" >&2
    exit 1
}
export OHOS_NDK_HOME
echo "OHOS_NDK_HOME: $OHOS_NDK_HOME"

llvm="$OHOS_NDK_HOME/native/llvm/bin"
sysroot="$OHOS_NDK_HOME/native/sysroot"
wrap_dir="$target_dir/ohos-toolchain"
mkdir -p "$wrap_dir"

for abi in "${abis[@]}"; do
    case "$abi" in
        arm64-v8a) triple=aarch64-unknown-linux-ohos; clang_target=aarch64-linux-ohos ;;
        x86_64)    triple=x86_64-unknown-linux-ohos;  clang_target=x86_64-linux-ohos ;;
        *) echo "未知 abi: $abi" >&2; exit 2 ;;
    esac

    # NDK 的 clang 不带按 triple 命名的入口，cc crate 与 rustc 链接都要一个：生成包装脚本。
    # -D__MUSL__：鸿蒙 libc 是 musl 变体，部分 C 依赖靠这个宏选分支（Rust 官方 ohos 平台说明同此）。
    for tool in clang clang++; do
        cat > "$wrap_dir/$triple-$tool" <<WRAP
#!/bin/sh
exec "$llvm/$tool" -target $clang_target --sysroot="$sysroot" -D__MUSL__ "\$@"
WRAP
        chmod +x "$wrap_dir/$triple-$tool"
    done

    up="$(echo "$triple" | tr 'a-z-' 'A-Z_')"
    lo="${triple//-/_}"
    export "CARGO_TARGET_${up}_LINKER=$wrap_dir/$triple-clang"
    export "CC_${lo}=$wrap_dir/$triple-clang"
    export "CXX_${lo}=$wrap_dir/$triple-clang++"
    export "AR_${lo}=$llvm/llvm-ar"

    args=(build -p wind-harmony --target "$triple")
    [[ "$profile" == "release" ]] && args+=(--release)
    (cd "$rust_dir" && cargo "${args[@]}")

    mkdir -p "$libs_dir/$abi"
    cp "$target_dir/$triple/$profile/libwind_harmony.so" "$libs_dir/$abi/"
    echo "OK: $abi → entry/libs/$abi/libwind_harmony.so ($(du -h "$libs_dir/$abi/libwind_harmony.so" | cut -f1))"
done
