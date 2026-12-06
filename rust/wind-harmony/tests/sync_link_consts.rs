//! 同步页按原文整串比对核心的配置文本与忙碌回绝、授权回跳地址时，ArkTS 侧会抄一份副本
//! （对应安卓的 SyncModel.kt）。ArkTS 单测不加载 native 库，取不到核心常量，所以由这里钉住副本：
//! 核心改字时这条会红。
//!
//! 鸿蒙端的同步页**还没写**，仓里暂无 `SyncModel.ets`：那时本用例只校验核心常量都在、非空
//! （常量改名 / 删除会让本文件编译失败，这一层照样守得住），并打印跳过原因；
//! 副本落地后（`entry/src/main/ets/**/SyncModel.ets` 里写 `export const NAME = '…'`）自动开始整串比对。

use std::path::{Path, PathBuf};

use wind_mobile::sync::{
    APP_REDIRECT, BACKEND_UNKNOWN, CLEAR_BUSY, CLEAR_UNKNOWN, IMPORT_UNKNOWN,
    LINK_ERR_BAD_PASSPHRASE, LINK_ERR_BROKEN, LINK_ERR_NEED_PASSPHRASE, LINK_ERR_OTHER_ACCOUNT,
    LINK_ERR_TOO_NEW, LINK_IMPORT_ADOPT_FAILED, LINK_IMPORT_BUSY, LINK_NEED_LOGIN, RELOGIN,
};

const CONSTS: [(&str, &str); 14] = [
    ("LINK_ERR_BROKEN", LINK_ERR_BROKEN),
    ("LINK_ERR_NEED_PASSPHRASE", LINK_ERR_NEED_PASSPHRASE),
    ("LINK_ERR_BAD_PASSPHRASE", LINK_ERR_BAD_PASSPHRASE),
    ("LINK_ERR_TOO_NEW", LINK_ERR_TOO_NEW),
    ("RELOGIN", RELOGIN),
    ("LINK_NEED_LOGIN", LINK_NEED_LOGIN),
    ("LINK_ERR_OTHER_ACCOUNT", LINK_ERR_OTHER_ACCOUNT),
    ("IMPORT_UNKNOWN", IMPORT_UNKNOWN),
    ("LINK_IMPORT_BUSY", LINK_IMPORT_BUSY),
    ("CLEAR_BUSY", CLEAR_BUSY),
    ("CLEAR_UNKNOWN", CLEAR_UNKNOWN),
    ("BACKEND_UNKNOWN", BACKEND_UNKNOWN),
    ("APP_REDIRECT", APP_REDIRECT),
    // 错误为「常量：原因」，ArkTS 按前缀比对
    ("LINK_IMPORT_ADOPT_FAILED", LINK_IMPORT_ADOPT_FAILED),
];

/// 在 ets 源码目录里找 `SyncModel.ets`（深度不限，找到第一个）
fn find_sync_model(dir: &Path) -> Option<PathBuf> {
    for entry in std::fs::read_dir(dir).ok()?.flatten() {
        let path = entry.path();
        if path.is_dir() {
            if let Some(found) = find_sync_model(&path) {
                return Some(found);
            }
        } else if path.file_name().is_some_and(|n| n == "SyncModel.ets") {
            return Some(path);
        }
    }
    None
}

/// 取 `export const NAME = '…'`（单双引号均可）的字符串值
fn ets_const<'a>(source: &'a str, name: &str) -> &'a str {
    let head = format!("export const {name} = ");
    let start = source
        .find(&head)
        .unwrap_or_else(|| panic!("SyncModel.ets 里没有 {name}"))
        + head.len();
    let quote = source[start..].chars().next().expect("常量没有值");
    assert!(quote == '\'' || quote == '"', "{name} 不是字符串字面量");
    let body = start + 1;
    let len = source[body..].find(quote).expect("字符串没有结尾");
    &source[body..body + len]
}

#[test]
fn core_link_messages_are_nonempty() {
    for (name, core) in CONSTS {
        assert!(!core.is_empty(), "核心的 {name} 不应为空串");
    }
}

#[test]
fn ets_copies_match_core_link_messages() {
    let ets_root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../entry/src/main/ets");
    let Some(model) = find_sync_model(&ets_root) else {
        eprintln!("跳过：鸿蒙端同步页尚未落地（找不到 SyncModel.ets），无副本可比对");
        return;
    };
    let source = std::fs::read_to_string(&model).expect("读 SyncModel.ets");
    for (name, core) in CONSTS {
        assert_eq!(
            ets_const(&source, name),
            core,
            "SyncModel.ets 的 {name} 与核心不一致"
        );
    }
}
