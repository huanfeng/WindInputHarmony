//! 异步构造 / 异步命令走的 with_core_stack：在默认栈会爆的深栈操作（构造 + ReloadConfig + 切方案）
//! 在它里面跑得通，且结果能带回调用线程。

use std::sync::Arc;
use wind_harmony::{EngineCommand, UiEventListener, WindCore, with_core_stack};

struct Quiet;
impl UiEventListener for Quiet {
    fn on_candidates(&self, _: wind_harmony::CandidateUpdate) {}
    fn on_hide_candidates(&self) {}
    fn on_status(&self, _: wind_harmony::InputStatus) {}
    fn on_notice(&self, _kind: wind_harmony::NoticeKind, _: String) {}
}

fn data_dir() -> String {
    format!(
        "{}/../../../WindInput/build_dev/data",
        env!("CARGO_MANIFEST_DIR")
    )
}

#[test]
fn construct_and_reload_on_core_stack() {
    let tmp = std::env::temp_dir().join(format!("wind-core-stack-{}", std::process::id()));
    let user = tmp.join("user");
    let local = tmp.join("local");
    std::fs::create_dir_all(&user).unwrap();
    std::fs::create_dir_all(&local).unwrap();
    let (u, l) = (
        user.to_string_lossy().into_owned(),
        local.to_string_lossy().into_owned(),
    );

    // 构造放在大栈线程里，结果（核心本身）带回测试线程
    let core: WindCore =
        with_core_stack(|| WindCore::new(&data_dir(), &u, &l, "wubi86", Arc::new(Quiet)));
    let core = Arc::new(core);
    // 深栈命令同样在大栈线程里跑
    let c = core.clone();
    assert!(with_core_stack(move || c.run_command(&EngineCommand::of(
        wind_harmony::CMD_RELOAD_CONFIG
    ))));
    assert!(!core.schemas().is_empty());
    let _ = std::fs::remove_dir_all(&tmp);
}
