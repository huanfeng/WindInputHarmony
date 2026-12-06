//! tracing → hilog。没有它，引擎侧问题在设备上只能盲猜（安卓 walking skeleton 首测就栽在这上面）。
//!
//! 直接调 NDK 的 `OH_LOG_Print`（libhilog_ndk.z.so），不引第三方 tracing-ohos：
//! 需要的只有「把一条事件格式化成一行字串交给 hilog」，几十行的事不值得多一个小众依赖。
//! `hdc shell hilog -T WindRust` 看日志。

use std::ffi::{CString, c_char, c_int, c_uint};
use std::fmt::Write as _;

use tracing::field::{Field, Visit};
use tracing::{Event, Level, Subscriber};
use tracing_subscriber::layer::{Context, Layer};

/// 日志 domain（0x0000–0xFFFF 由应用自定），与 ArkTS 侧 `hilog` 调用保持同一个值。
const DOMAIN: c_uint = 0x0057;
const TAG: &std::ffi::CStr = c"WindRust";
/// `LOG_APP`：应用日志
const LOG_APP: c_int = 0;

#[link(name = "hilog_ndk.z")]
unsafe extern "C" {
    fn OH_LOG_Print(
        ty: c_int,
        level: c_int,
        domain: c_uint,
        tag: *const c_char,
        fmt: *const c_char,
        ...
    ) -> c_int;
}

fn hilog_level(level: &Level) -> c_int {
    // hilog: DEBUG=3 INFO=4 WARN=5 ERROR=6（TRACE 并入 DEBUG）
    match *level {
        Level::TRACE | Level::DEBUG => 3,
        Level::INFO => 4,
        Level::WARN => 5,
        Level::ERROR => 6,
    }
}

#[derive(Default)]
struct Line(String);

impl Visit for Line {
    fn record_debug(&mut self, field: &Field, value: &dyn std::fmt::Debug) {
        if field.name() == "message" {
            let _ = write!(self.0, "{value:?}");
        } else {
            let _ = write!(self.0, " {}={value:?}", field.name());
        }
    }

    fn record_str(&mut self, field: &Field, value: &str) {
        if field.name() == "message" {
            self.0.push_str(value);
        } else {
            let _ = write!(self.0, " {}={value}", field.name());
        }
    }
}

pub struct HilogLayer;

impl<S: Subscriber> Layer<S> for HilogLayer {
    fn on_event(&self, event: &Event<'_>, _ctx: Context<'_, S>) {
        let meta = event.metadata();
        let mut line = Line(format!("[{}] ", meta.target()));
        event.record(&mut line);
        // 内嵌 NUL 会让 CString 失败：替换掉而不是丢整条
        let text = CString::new(line.0.replace('\0', "\\0")).unwrap_or_default();
        // `%{public}s`：hilog 默认把 %s 参数打码成 <private>，引擎日志不含输入内容，按公开输出
        unsafe {
            OH_LOG_Print(
                LOG_APP,
                hilog_level(meta.level()),
                DOMAIN,
                TAG.as_ptr(),
                c"%{public}s".as_ptr(),
                text.as_ptr(),
            );
        }
    }
}

/// 安装 hilog 订阅者；重复调用无害。`filter` 空串 = `info`。
pub fn init(filter: &str) {
    use tracing_subscriber::layer::SubscriberExt;
    use tracing_subscriber::util::SubscriberInitExt;
    let filter = if filter.is_empty() { "info" } else { filter };
    let _ = tracing_subscriber::registry()
        .with(tracing_subscriber::EnvFilter::new(filter))
        .with(HilogLayer)
        .try_init();
}
