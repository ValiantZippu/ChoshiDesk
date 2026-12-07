//! ChoshiDesk second-screen engine (澄視デスク).
//!
//! Owns the parts of the Windows ⇄ Android link that the upstream remote
//! desktop core does not model:
//!
//! * [`usb_inspector`] — USB link-speed inspection through the Windows hub
//!   IOCTLs, used to cap the stream bitrate for the cable actually in use.
//! * [`bitrate`] — the AIMD encoder-target controller fed by the tablet's
//!   50 ms telemetry ACK, hard-capped by the negotiated USB link speed.
//! * [`lane`] — the desktop end of the express socket: it feeds telemetry ACKs
//!   into the controller and publishes the current encoder target.
//! * [`tablet_lane`] — the tablet end of the same socket (Android): it samples
//!   queue delay, drops and socket RTT and sends the telemetry ACKs.
//! * [`display_lock`] — hardware-ID monitor lock and 16:10 resolution presets,
//!   so an external HDMI/USB-C display cannot shift the tablet stream.
//! * [`sharp_frame`] — idle gate that requests one refinement pass after
//!   stylus/mouse input stops, so fine lines and text snap back to sharpness.
//! * [`usb_bridge`] — the non-hijacking `adb forward` transport with cable
//!   replug recovery. No AOA, so MTP and `adb` debugging keep working.
//! * [`input_lane`] — the fixed 20-byte express input packet that travels on
//!   its own `TCP_NODELAY` socket, ahead of the video lane.
//! * [`input_dispatch`] — turns those packets into pen, touch, mouse and key
//!   injection, keeping the multi-touch contact set between records.
//! * [`stylus`] — synthetic pen, multi-touch and HID passthrough injection.

pub mod bitrate;
pub mod display_lock;
pub mod input_dispatch;
pub mod input_lane;
pub mod kvm;
pub mod lane;
pub mod panel;
pub mod session;
pub mod sharp_frame;
pub mod stylus;
#[cfg(any(target_os = "android", test))]
pub mod tablet_lane;
pub mod usb_bridge;
pub mod usb_inspector;

use serde::Serialize;

pub const ENGINE_NAME: &str = "choshi-core";
pub const ENGINE_VERSION: &str = env!("CARGO_PKG_VERSION");

#[derive(Debug, thiserror::Error)]
pub enum ChoshiError {
    #[error("not supported on this platform: {0}")]
    Unsupported(&'static str),
    #[error("io error: {0}")]
    Io(#[from] std::io::Error),
    #[error("adb error: {0}")]
    Adb(String),
    #[error("win32 error: {0}")]
    Win32(String),
    #[error("invalid express input packet")]
    InvalidPacket,
    #[error("invalid panel metrics: {0}")]
    InvalidPanel(String),
    #[error("invalid control frame: {0}")]
    InvalidControl(String),
}

pub type Result<T> = std::result::Result<T, ChoshiError>;

/// Snapshot of what this build can do on the host it is running on.
#[derive(Debug, Clone, Serialize)]
pub struct EngineReport {
    pub name: &'static str,
    pub version: &'static str,
    pub os: &'static str,
    pub arch: &'static str,
    pub usb_link_inspector: bool,
    pub adb_transport: bool,
    pub synthetic_pen: bool,
    pub synthetic_touch: bool,
    pub hid_passthrough: bool,
    pub express_packet_bytes: usize,
    pub adb_path: Option<String>,
}

pub fn engine_report() -> EngineReport {
    EngineReport {
        name: ENGINE_NAME,
        version: ENGINE_VERSION,
        os: std::env::consts::OS,
        arch: std::env::consts::ARCH,
        usb_link_inspector: usb_inspector::is_supported(),
        adb_transport: true,
        synthetic_pen: stylus::is_supported(),
        synthetic_touch: stylus::is_supported(),
        hid_passthrough: stylus::is_supported(),
        express_packet_bytes: input_lane::EXPRESS_PACKET_LEN,
        adb_path: usb_bridge::find_adb().map(|p| p.display().to_string()),
    }
}

pub fn engine_report_json() -> String {
    match serde_json::to_string(&engine_report()) {
        Ok(json) => json,
        Err(err) => {
            log::error!("failed to serialize engine report: {err}");
            format!(
                r#"{{"name":"{ENGINE_NAME}","version":"{ENGINE_VERSION}","os":"{}","arch":"{}"}}"#,
                std::env::consts::OS,
                std::env::consts::ARCH
            )
        }
    }
}
