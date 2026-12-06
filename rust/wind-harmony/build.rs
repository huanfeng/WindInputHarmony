//! 鸿蒙目标：链接 libace_napi.z.so 与 NDK sysroot（napi-build-ohos 读 `OHOS_NDK_HOME`）。
//! host 构建（跑单测）什么都不做——构建脚本本身跑在 host 上，只能看环境变量判断目标。
fn main() {
    println!("cargo:rerun-if-env-changed=OHOS_NDK_HOME");
    if std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("ohos") {
        napi_build_ohos::setup();
    }
}
