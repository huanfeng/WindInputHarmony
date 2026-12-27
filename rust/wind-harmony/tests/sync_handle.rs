//! 同步句柄的接通冒烟（安卓仓没有对应用例，这里补上）：构造、读设置 / 状态、拒绝非法设置、关停。
//! 同步逻辑本身（加密、后端、冲突）在主仓 wind-mobile 里测，这里只验绑定层这一段形状对得上。

use std::sync::Arc;

use wind_harmony::{CandidateUpdate, InputStatus, SyncHandle, UiEventListener, WindCore};

struct Silent;
impl UiEventListener for Silent {
    fn on_candidates(&self, _u: CandidateUpdate) {}
    fn on_hide_candidates(&self) {}
    fn on_status(&self, _s: InputStatus) {}
    fn on_notice(&self, _kind: wind_harmony::NoticeKind, _t: String) {}
}

fn data_dir() -> std::path::PathBuf {
    std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../entry/src/main/resources/rawfile/data")
}

#[test]
fn sync_handle_reads_settings_and_status_as_json() {
    let root = std::env::temp_dir().join("wind-harmony-test-sync-handle");
    let _ = std::fs::remove_dir_all(&root);
    let (user, local) = (root.join("u"), root.join("l"));
    let core = WindCore::new(
        &data_dir().to_string_lossy(),
        &user.to_string_lossy(),
        &local.to_string_lossy(),
        "wubi86",
        Arc::new(Silent),
    );
    let sync = SyncHandle::new(
        &core,
        &user.to_string_lossy(),
        &local.to_string_lossy(),
        "测试机",
        "Huawei Test",
        false,
    );

    let settings = sync.get_settings();
    assert!(is_json_object(&settings), "设置应是 JSON 对象：{settings}");
    let status = sync.status();
    assert!(is_json_object(&status), "状态应是 JSON 对象：{status}");

    assert!(sync.set_settings("不是 JSON").is_err(), "非法设置应被拒绝");
    sync.shutdown();
    sync.shutdown(); // 幂等
}

/// commandAsync 把句柄的克隆带进工作线程：克隆共用同一个同步实例，别的线程上发命令得到与原句柄一致的回执。
#[test]
fn cloned_handle_commands_from_worker_thread() {
    let root = std::env::temp_dir().join("wind-harmony-test-sync-clone");
    let _ = std::fs::remove_dir_all(&root);
    let (user, local) = (root.join("u"), root.join("l"));
    let core = WindCore::new(
        &data_dir().to_string_lossy(),
        &user.to_string_lossy(),
        &local.to_string_lossy(),
        "wubi86",
        Arc::new(Silent),
    );
    let sync = SyncHandle::new(
        &core,
        &user.to_string_lossy(),
        &local.to_string_lossy(),
        "测试机",
        "Huawei Test",
        false,
    );
    let worker = sync.clone();
    let reply = std::thread::spawn(move || worker.command("list_devices", ""))
        .join()
        .expect("工作线程不应 panic");
    assert_eq!(
        reply,
        sync.command("list_devices", ""),
        "克隆与原句柄应是同一个同步实例"
    );
    sync.shutdown();
}

/// 只判「像不像 JSON 对象」：避免为一条冒烟用例给 dev-dependencies 再加 serde_json。
fn is_json_object(text: &str) -> bool {
    let t = text.trim();
    t.starts_with('{') && t.ends_with('}')
}
