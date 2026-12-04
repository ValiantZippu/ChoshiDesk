//! Non-hijacking USB transport over `adb forward`.
//!
//! ChoshiDesk deliberately avoids Android Open Accessory mode: AOA takes the
//! USB interface away from MTP and ADB, which breaks Windows Explorer file
//! transfer and the user's debugger. Instead the tablet app listens on two
//! local ports and the desktop asks `adb` to forward them:
//!
//! * the video/audio bulk lane, and
//! * the express input lane (its socket sets `TCP_NODELAY` on the tablet side).
//!
//! A 500 ms watcher survives cable replugs: when the device disappears the
//! forwards are dropped, and when it comes back `adb forward --remove-all` plus
//! a fresh pair of forwards restores both lanes without restarting the app.

use std::{
    env,
    ffi::OsStr,
    path::{Path, PathBuf},
    process::{Command, Output, Stdio},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    thread::{self, JoinHandle},
    time::{Duration, Instant},
};

use serde::Serialize;

use crate::{ChoshiError, Result};

pub const DEFAULT_VIDEO_PORT: u16 = 7001;
pub const DEFAULT_INPUT_PORT: u16 = 7002;

/// How often the watcher polls `adb devices`.
pub const WATCH_INTERVAL: Duration = Duration::from_millis(500);
/// How often a live link re-verifies its forwards (catches an adb server restart).
const VERIFY_INTERVAL: Duration = Duration::from_secs(15);
/// Upper bound for a single adb invocation.
const ADB_TIMEOUT: Duration = Duration::from_secs(5);
/// Delay before retrying a failed forward setup.
const RETRY_INTERVAL: Duration = Duration::from_millis(1_500);

#[derive(Debug, Clone)]
pub struct AdbBridgeConfig {
    pub adb_path: Option<PathBuf>,
    /// Device serial to pin. `None` picks the first authorised device.
    pub serial: Option<String>,
    pub video_port: u16,
    pub input_port: u16,
}

impl Default for AdbBridgeConfig {
    fn default() -> Self {
        Self {
            adb_path: None,
            serial: None,
            video_port: DEFAULT_VIDEO_PORT,
            input_port: DEFAULT_INPUT_PORT,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum AdbLinkState {
    Stopped,
    WaitingForDevice,
    Forwarded,
    Error,
}

#[derive(Debug, Clone, Serialize)]
pub struct AdbForward {
    pub lane: String,
    pub local_port: u16,
    pub remote_port: u16,
}

#[derive(Debug, Clone, Serialize)]
pub struct AdbBridgeStatus {
    pub state: AdbLinkState,
    pub serial: Option<String>,
    pub adb_path: Option<String>,
    pub video_port: u16,
    pub input_port: u16,
    pub forwards: Vec<AdbForward>,
    pub reconnect_count: u32,
    pub last_error: Option<String>,
}

impl Default for AdbBridgeStatus {
    fn default() -> Self {
        Self {
            state: AdbLinkState::Stopped,
            serial: None,
            adb_path: None,
            video_port: DEFAULT_VIDEO_PORT,
            input_port: DEFAULT_INPUT_PORT,
            forwards: Vec::new(),
            reconnect_count: 0,
            last_error: None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AdbDevice {
    pub serial: String,
    pub state: String,
    pub model: String,
}

struct BridgeShared {
    adb: PathBuf,
    config: AdbBridgeConfig,
    stop: AtomicBool,
    status: Mutex<AdbBridgeStatus>,
}

struct AdbBridge {
    shared: Arc<BridgeShared>,
    worker: Option<JoinHandle<()>>,
}

static BRIDGE: Mutex<Option<AdbBridge>> = Mutex::new(None);
static LAST_STATUS: Mutex<Option<AdbBridgeStatus>> = Mutex::new(None);

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

impl BridgeShared {
    fn snapshot(&self) -> AdbBridgeStatus {
        lock(&self.status).clone()
    }

    fn update<F: FnOnce(&mut AdbBridgeStatus)>(&self, change: F) {
        change(&mut lock(&self.status));
    }

    fn set_waiting(&self, error: Option<String>) {
        self.update(|status| {
            status.state = AdbLinkState::WaitingForDevice;
            status.serial = None;
            status.forwards.clear();
            status.last_error = error;
        });
    }

    fn set_error(&self, message: String) {
        let mut status = lock(&self.status);
        // The retry loop calls this every RETRY_INTERVAL while adb is down, so
        // only the first failure of a run is worth a log line.
        if status.state != AdbLinkState::Error
            || status.last_error.as_deref() != Some(message.as_str())
        {
            log::warn!("choshi adb: {message}");
        }
        status.state = AdbLinkState::Error;
        status.forwards.clear();
        status.last_error = Some(message);
    }

    fn list_devices(&self) -> Result<Vec<AdbDevice>> {
        let output = run_adb(&self.adb, ["devices", "-l"])?;
        Ok(parse_adb_devices(&output))
    }

    fn pick_device(&self, devices: &[AdbDevice]) -> Option<String> {
        match self.config.serial.as_deref() {
            Some(wanted) => devices
                .iter()
                .find(|d| d.serial == wanted && d.state == "device")
                .map(|d| d.serial.clone()),
            None => devices
                .iter()
                .find(|d| d.state == "device")
                .map(|d| d.serial.clone()),
        }
    }

    fn install_forwards(&self, serial: &str) -> Result<Vec<AdbForward>> {
        // A stale forward survives a replug and then silently points at a dead
        // socket, so the whole table is dropped before the pair is re-added.
        let _ = run_adb(&self.adb, ["forward", "--remove-all"]);

        let video = self.config.video_port.to_string();
        let input = self.config.input_port.to_string();
        run_adb(
            &self.adb,
            [
                "-s",
                serial,
                "forward",
                &format!("tcp:{video}"),
                &format!("tcp:{video}"),
            ],
        )?;
        run_adb(
            &self.adb,
            [
                "-s",
                serial,
                "forward",
                &format!("tcp:{input}"),
                &format!("tcp:{input}"),
            ],
        )?;
        Ok(vec![
            AdbForward {
                lane: "video".to_owned(),
                local_port: self.config.video_port,
                remote_port: self.config.video_port,
            },
            AdbForward {
                lane: "input".to_owned(),
                local_port: self.config.input_port,
                remote_port: self.config.input_port,
            },
        ])
    }

    fn forwards_present(&self) -> bool {
        let Ok(list) = run_adb(&self.adb, ["forward", "--list"]) else {
            return false;
        };
        let video = format!("tcp:{}", self.config.video_port);
        let input = format!("tcp:{}", self.config.input_port);
        let mut has_video = false;
        let mut has_input = false;
        for token in list.split_whitespace() {
            if token == video {
                has_video = true;
            } else if token == input {
                has_input = true;
            }
        }
        has_video && has_input
    }

    fn sleep_until_stop(&self, duration: Duration) {
        let deadline = Instant::now() + duration;
        while Instant::now() < deadline {
            if self.stop.load(Ordering::SeqCst) {
                return;
            }
            thread::sleep(Duration::from_millis(50));
        }
    }
}

fn worker(shared: Arc<BridgeShared>) {
    let mut last_verify = Instant::now();
    while !shared.stop.load(Ordering::SeqCst) {
        let devices = match shared.list_devices() {
            Ok(devices) => devices,
            Err(err) => {
                shared.set_error(err.to_string());
                shared.sleep_until_stop(RETRY_INTERVAL);
                continue;
            }
        };

        let Some(serial) = shared.pick_device(&devices) else {
            shared.set_waiting(Some(
                "waiting for an authorised USB device (check the tablet's debug prompt)".to_owned(),
            ));
            shared.sleep_until_stop(WATCH_INTERVAL);
            continue;
        };

        let needs_setup = {
            let status = lock(&shared.status);
            status.serial.as_deref() != Some(serial.as_str())
                || status.state != AdbLinkState::Forwarded
                || status.forwards.len() != 2
        };
        let stale =
            !needs_setup && last_verify.elapsed() >= VERIFY_INTERVAL && !shared.forwards_present();

        if needs_setup || stale {
            match shared.install_forwards(&serial) {
                Ok(forwards) => {
                    if needs_setup {
                        log::info!("choshi adb: forwarded {forwards:?} to {serial}");
                    } else {
                        log::trace!("choshi adb: restored forwards {forwards:?} for {serial}");
                    }
                    shared.update(|status| {
                        status.state = AdbLinkState::Forwarded;
                        status.serial = Some(serial.clone());
                        status.forwards = forwards;
                        status.reconnect_count = status.reconnect_count.saturating_add(1);
                        status.last_error = None;
                    });
                    last_verify = Instant::now();
                }
                Err(err) => {
                    shared.set_error(err.to_string());
                    shared.sleep_until_stop(RETRY_INTERVAL);
                    continue;
                }
            }
        } else if last_verify.elapsed() >= VERIFY_INTERVAL {
            last_verify = Instant::now();
        }

        shared.sleep_until_stop(WATCH_INTERVAL);
    }

    if shared.snapshot().state == AdbLinkState::Forwarded {
        let _ = run_adb(&shared.adb, ["forward", "--remove-all"]);
    }
}

/// Start the watcher. Calling it while a bridge is running returns the live
/// status instead of spawning a second one.
pub fn start(config: AdbBridgeConfig) -> Result<AdbBridgeStatus> {
    if config.video_port == 0 || config.input_port == 0 {
        return Err(ChoshiError::Adb(
            "forward ports must be non-zero".to_owned(),
        ));
    }
    if config.video_port == config.input_port {
        return Err(ChoshiError::Adb(
            "video and input lanes need distinct ports".to_owned(),
        ));
    }
    let adb = resolve_adb(config.adb_path.as_deref()).ok_or_else(|| {
        ChoshiError::Adb(
            "adb not found; install Android platform-tools or set CHOSHI_ADB to adb.exe".to_owned(),
        )
    })?;

    let mut guard = lock(&BRIDGE);
    if let Some(bridge) = guard.as_ref() {
        return Ok(bridge.shared.snapshot());
    }

    let status = AdbBridgeStatus {
        adb_path: Some(adb.display().to_string()),
        video_port: config.video_port,
        input_port: config.input_port,
        ..AdbBridgeStatus::default()
    };
    let shared = Arc::new(BridgeShared {
        adb,
        config,
        stop: AtomicBool::new(false),
        status: Mutex::new(status.clone()),
    });
    let worker_shared = shared.clone();
    let handle = thread::Builder::new()
        .name("choshi-adb".to_owned())
        .spawn(move || worker(worker_shared))?;

    *guard = Some(AdbBridge {
        shared,
        worker: Some(handle),
    });
    *lock(&LAST_STATUS) = Some(status.clone());
    Ok(status)
}

/// Stop the watcher and drop the forwards it installed.
pub fn stop() -> AdbBridgeStatus {
    let bridge = lock(&BRIDGE).take();
    let status = match bridge {
        Some(mut bridge) => {
            bridge.shared.stop.store(true, Ordering::SeqCst);
            if let Some(handle) = bridge.worker.take() {
                if handle.join().is_err() {
                    log::warn!("choshi adb worker panicked");
                }
            }
            bridge.shared.update(|status| {
                status.state = AdbLinkState::Stopped;
                status.forwards.clear();
                status.serial = None;
            });
            bridge.shared.snapshot()
        }
        None => lock(&LAST_STATUS).clone().unwrap_or_default(),
    };
    *lock(&LAST_STATUS) = Some(status.clone());
    status
}

pub fn status() -> AdbBridgeStatus {
    if let Some(bridge) = lock(&BRIDGE).as_ref() {
        return bridge.shared.snapshot();
    }
    lock(&LAST_STATUS).clone().unwrap_or_default()
}

pub fn status_json() -> String {
    serialize_status(&status())
}

pub fn start_json(config: AdbBridgeConfig) -> String {
    let video_port = config.video_port;
    let input_port = config.input_port;
    match start(config) {
        Ok(status) => serialize_status(&status),
        Err(err) => serialize_status(&AdbBridgeStatus {
            state: AdbLinkState::Error,
            video_port,
            input_port,
            last_error: Some(err.to_string()),
            ..AdbBridgeStatus::default()
        }),
    }
}

fn serialize_status(status: &AdbBridgeStatus) -> String {
    match serde_json::to_string(status) {
        Ok(json) => json,
        Err(err) => {
            log::error!("failed to serialize adb status: {err}");
            r#"{"state":"error","last_error":"serialization failed"}"#.to_owned()
        }
    }
}

fn resolve_adb(explicit: Option<&Path>) -> Option<PathBuf> {
    if let Some(path) = explicit {
        if path.is_file() {
            return Some(path.to_path_buf());
        }
    }
    find_adb()
}

/// Locate `adb.exe` from the environment, PATH, or the standard SDK install
/// locations.
pub fn find_adb() -> Option<PathBuf> {
    for key in ["CHOSHI_ADB", "ADB_PATH", "ANDROID_ADB"] {
        if let Ok(value) = env::var(key) {
            let path = PathBuf::from(value);
            if path.is_file() {
                return Some(path);
            }
        }
    }

    let exe = if cfg!(windows) { "adb.exe" } else { "adb" };
    if let Some(paths) = env::var_os("PATH") {
        for dir in env::split_paths(&paths) {
            let candidate = dir.join(exe);
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }

    let mut roots: Vec<PathBuf> = Vec::new();
    if let Ok(local) = env::var("LOCALAPPDATA") {
        roots.push(PathBuf::from(local).join("Android").join("Sdk"));
    }
    if let Ok(home) = env::var("USERPROFILE") {
        let home = PathBuf::from(home);
        roots.push(
            home.join("AppData")
                .join("Local")
                .join("Android")
                .join("Sdk"),
        );
        roots.push(home.join("Android").join("Sdk"));
    }
    if let Ok(home) = env::var("HOME") {
        roots.push(PathBuf::from(home).join("Android").join("Sdk"));
    }
    roots.push(PathBuf::from("C:/Android"));
    roots.push(PathBuf::from("C:/platform-tools"));
    for root in roots {
        for candidate in [root.join("platform-tools").join(exe), root.join(exe)] {
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}

fn parse_adb_devices(output: &str) -> Vec<AdbDevice> {
    output
        .lines()
        .skip(1)
        .filter_map(|line| {
            let mut fields = line.split_whitespace();
            let serial = fields.next()?.to_owned();
            let state = fields.next()?.to_owned();
            if serial.starts_with('*') {
                return None;
            }
            let model = fields
                .find_map(|field| field.strip_prefix("model:"))
                .unwrap_or_default()
                .replace('_', " ");
            Some(AdbDevice {
                serial,
                state,
                model,
            })
        })
        .collect()
}

fn run_adb<I, S>(adb: &Path, args: I) -> Result<String>
where
    I: IntoIterator<Item = S>,
    S: AsRef<OsStr>,
{
    let mut command = Command::new(adb);
    command.args(args);
    let output = run_capture(command)?;
    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr).trim().to_owned();
        let stdout = String::from_utf8_lossy(&output.stdout).trim().to_owned();
        return Err(ChoshiError::Adb(if stderr.is_empty() {
            stdout
        } else {
            stderr
        }));
    }
    Ok(String::from_utf8_lossy(&output.stdout).trim().to_owned())
}

fn run_capture(mut command: Command) -> Result<Output> {
    command
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    hide_console(&mut command);

    let mut child = command.spawn()?;
    let deadline = Instant::now() + ADB_TIMEOUT;
    loop {
        if child.try_wait()?.is_some() {
            return Ok(child.wait_with_output()?);
        }
        if Instant::now() >= deadline {
            let _ = child.kill();
            let _ = child.wait();
            return Err(ChoshiError::Adb(format!(
                "adb timed out after {}s",
                ADB_TIMEOUT.as_secs()
            )));
        }
        thread::sleep(Duration::from_millis(10));
    }
}

#[cfg(windows)]
fn hide_console(command: &mut Command) {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    command.creation_flags(CREATE_NO_WINDOW);
}

#[cfg(not(windows))]
fn hide_console(_command: &mut Command) {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_authorised_and_offline_devices() {
        let output = "List of devices attached\n\
                      R58M12345\tdevice product:beyond1lte model:SM_T725N device:beyond1lte transport_id:1\n\
                      1234567890\tunauthorized transport_id:2\n";
        let devices = parse_adb_devices(output);
        assert_eq!(devices.len(), 2);
        assert_eq!(devices[0].serial, "R58M12345");
        assert_eq!(devices[0].state, "device");
        assert_eq!(devices[0].model, "SM T725N");
        assert_eq!(devices[1].state, "unauthorized");
    }

    #[test]
    fn empty_adb_output_has_no_devices() {
        assert!(parse_adb_devices("List of devices attached\n\n").is_empty());
    }
}
