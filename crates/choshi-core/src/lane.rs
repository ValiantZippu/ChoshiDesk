//! Desktop end of the express lane.
//!
//! The tablet listens on the forwarded input port and the desktop connects to
//! it through `adb forward`. The socket is read-only here: everything the
//! tablet writes is either an input packet (handled elsewhere) or a telemetry
//! ACK, which drives [`crate::bitrate::BitrateController`].
//!
//! The latest controller target is published in [`target_kbps`] so the video
//! QoS layer can read it without sharing a handle. `0` means no lane is
//! connected, and the QoS layer then keeps its own controller.

use std::{
    collections::HashMap,
    io::{ErrorKind, Read, Write},
    net::{SocketAddr, TcpStream},
    sync::{
        atomic::{AtomicBool, AtomicU32, Ordering},
        Arc, Mutex,
    },
    thread::{self, JoinHandle},
    time::Duration,
};

use serde::Serialize;

use crate::{
    bitrate::{BitrateController, ACK_INTERVAL_MS},
    input_dispatch::InputDispatch,
    input_lane::{encode_control, ExpressFrame, ExpressFrameReader},
    sharp_frame::SharpFrameGate,
    usb_inspector::UsbLinkSpeed,
    ChoshiError, Result,
};

/// Upper bound for one loopback connect attempt.
const CONNECT_TIMEOUT: Duration = Duration::from_millis(500);
/// Delay between reconnect attempts while the tablet is not listening.
const RETRY_INTERVAL: Duration = Duration::from_millis(750);
/// How long a blocking read waits before the stop flag is checked again.
const READ_POLL: Duration = Duration::from_millis(250);
/// Telemetry arrives every 50 ms, so this buffer never accumulates.
const READ_CHUNK: usize = 512;
/// The lane is idle when the newest ACK is older than this. Four missed ACKs
/// stop the controller from capping the encoder with a stale target.
const ACK_STALE_AFTER: Duration = Duration::from_millis(4 * ACK_INTERVAL_MS as u64);

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LaneConfig {
    /// Device the lane belongs to; also the registry key.
    pub serial: String,
    /// Local port that `adb forward` maps to the tablet's listener.
    pub port: u16,
    pub speed: UsbLinkSpeed,
}

impl Default for LaneConfig {
    fn default() -> Self {
        Self {
            serial: String::new(),
            port: crate::usb_bridge::DEFAULT_INPUT_PORT,
            speed: UsbLinkSpeed::Unknown,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum LaneState {
    Stopped,
    Connecting,
    Connected,
}

#[derive(Debug, Clone, Serialize)]
pub struct LaneStatus {
    pub serial: String,
    pub state: LaneState,
    pub port: u16,
    pub speed: UsbLinkSpeed,
    pub target_kbps: u32,
    pub telemetry_frames: u64,
    pub input_packets: u64,
    pub reconnect_count: u32,
    pub last_error: Option<String>,
}

impl Default for LaneStatus {
    fn default() -> Self {
        Self {
            serial: String::new(),
            state: LaneState::Stopped,
            port: LaneConfig::default().port,
            speed: UsbLinkSpeed::Unknown,
            target_kbps: 0,
            telemetry_frames: 0,
            input_packets: 0,
            reconnect_count: 0,
            last_error: None,
        }
    }
}

struct Shared {
    config: LaneConfig,
    stop: AtomicBool,
    status: Mutex<LaneStatus>,
    target_kbps: AtomicU32,
    sharp_frame: Mutex<SharpFrameGate>,
    /// Clone of the live socket, used for desktop-to-tablet control frames.
    /// The reader loop keeps the original; `None` means no connection.
    writer: Mutex<Option<TcpStream>>,
}

struct Lane {
    shared: Arc<Shared>,
    worker: Option<JoinHandle<()>>,
}

static LANES: Mutex<Option<HashMap<String, Lane>>> = Mutex::new(None);
static LAST_STATUS: Mutex<Option<HashMap<String, LaneStatus>>> = Mutex::new(None);
/// Last control block per device. The panel can push values while the cable is
/// out, so the newest block is replayed as soon as the lane reconnects.
static CONTROL_CACHE: Mutex<Option<HashMap<String, String>>> = Mutex::new(None);

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

fn with_lanes<T>(f: impl FnOnce(&mut HashMap<String, Lane>) -> T) -> T {
    let mut guard = lock(&LANES);
    f(guard.get_or_insert_with(HashMap::new))
}

fn with_control_cache<T>(f: impl FnOnce(&mut HashMap<String, String>) -> T) -> T {
    let mut guard = lock(&CONTROL_CACHE);
    f(guard.get_or_insert_with(HashMap::new))
}

fn with_last_statuses<T>(f: impl FnOnce(&mut HashMap<String, LaneStatus>) -> T) -> T {
    let mut guard = lock(&LAST_STATUS);
    f(guard.get_or_insert_with(HashMap::new))
}

fn lane_snapshots() -> Vec<Arc<Shared>> {
    with_lanes(|lanes| lanes.values().map(|lane| lane.shared.clone()).collect())
}

impl Shared {
    fn snapshot(&self) -> LaneStatus {
        lock(&self.status).clone()
    }

    fn update<F: FnOnce(&mut LaneStatus)>(&self, change: F) {
        change(&mut lock(&self.status));
    }
}

/// The frame handler, kept separate from the socket loop so it can be tested
/// without a real link.
pub struct LaneSession {
    controller: BitrateController,
    telemetry_frames: u64,
}

impl LaneSession {
    pub fn new(speed: UsbLinkSpeed) -> Self {
        Self {
            controller: BitrateController::for_link(speed),
            telemetry_frames: 0,
        }
    }

    /// Feeds one decoded frame. Input packets are not for this end, so only a
    /// telemetry ACK moves the target.
    pub fn on_frame(&mut self, frame: ExpressFrame) -> Option<u32> {
        let ExpressFrame::Telemetry(telemetry) = frame else {
            return None;
        };
        self.telemetry_frames += 1;
        Some(self.controller.on_telemetry(telemetry.into()))
    }

    pub fn target_kbps(&self) -> u32 {
        self.controller.target_kbps()
    }

    pub fn telemetry_frames(&self) -> u64 {
        self.telemetry_frames
    }
}

/// Pinned encoder target set from the desktop UI, or `0` for automatic.
static MANUAL_KBPS: AtomicU32 = AtomicU32::new(0);

/// Whether the device panel wants the lossless static refinement pass. It is
/// desktop-wide because the video service hook has no per-device context.
static STATIC_CRISP: AtomicBool = AtomicBool::new(false);

/// Pins the encoder target above the AIMD controller so the manual bitrate
/// slider from the device panel reaches the encoder. `0` restores automatic.
pub fn set_manual_kbps(kbps: u32) {
    MANUAL_KBPS.store(kbps.min(200_000), Ordering::SeqCst);
}

pub fn manual_kbps() -> u32 {
    MANUAL_KBPS.load(Ordering::SeqCst)
}

pub fn set_static_crisp(enabled: bool) {
    STATIC_CRISP.store(enabled, Ordering::SeqCst);
}

pub fn static_crisp() -> bool {
    STATIC_CRISP.load(Ordering::SeqCst)
}

/// Highest target any live lane currently requests, or `0` when no telemetry
/// has arrived. The video QoS hook stays no-argument so the upstream service
/// path is unchanged; with one wired device this is exactly its target.
/// A manual value, when set, wins over every lane.
pub fn target_kbps() -> u32 {
    let manual = manual_kbps();
    if manual > 0 {
        return manual;
    }
    lane_snapshots()
        .iter()
        .map(|lane| lane.target_kbps.load(Ordering::SeqCst))
        .max()
        .unwrap_or(0)
}

/// Writes one desktop-to-tablet control frame on `serial`'s express socket.
/// The payload is cached even when that device has no live connection, so the
/// lane replays it on the next connect instead of losing the user's choice.
pub fn send_control(serial: &str, payload: &str) -> Result<bool> {
    let serial = serial.trim();
    if serial.is_empty() {
        return Ok(false);
    }
    let frame = encode_control(payload)?;
    if let Ok(settings) = serde_json::from_str::<serde_json::Value>(payload) {
        if let Some(enabled) = settings
            .get("static_crisp")
            .and_then(|value| value.as_bool())
        {
            set_static_crisp(enabled);
        }
        if let Some(kbps) = settings
            .get("bitrate_kbps")
            .and_then(|value| value.as_u64())
        {
            set_manual_kbps(kbps.min(u32::MAX as u64) as u32);
        }
    }
    let Some(shared) = with_lanes(|lanes| lanes.get(serial).map(|lane| lane.shared.clone())) else {
        with_control_cache(|cache| {
            cache.insert(serial.to_owned(), payload.to_owned());
        });
        return Ok(false);
    };
    // Cache and write under the same lock the reconnect replay uses, so an
    // older cached block can never be written after a newer one.
    let mut writer = lock(&shared.writer);
    with_control_cache(|cache| {
        cache.insert(serial.to_owned(), payload.to_owned());
    });
    match writer.as_mut() {
        Some(stream) => match stream.write_all(&frame) {
            Ok(()) => Ok(true),
            Err(err) => {
                *writer = None;
                Err(err.into())
            }
        },
        None => Ok(false),
    }
}

/// Returns `true` once per input pause, after [`crate::sharp_frame::IDLE_AFTER`]
/// of silence. The video service answers it with one static refinement pass.
pub fn take_sharp_frame_request() -> bool {
    let now = std::time::Instant::now();
    let requested = lane_snapshots()
        .iter()
        .any(|lane| lock(&lane.sharp_frame).poll(now));
    requested && static_crisp()
}

pub fn start(config: LaneConfig) -> Result<LaneStatus> {
    let serial = config.serial.trim();
    if serial.is_empty() {
        return Err(ChoshiError::Adb(
            "express lane needs a device serial".to_owned(),
        ));
    }
    if config.port == 0 {
        return Err(ChoshiError::Adb("express lane port is zero".to_owned()));
    }
    let serial = serial.to_owned();
    if let Some(status) = with_lanes(|lanes| lanes.get(&serial).map(|lane| lane.shared.snapshot()))
    {
        return Ok(status);
    }
    if with_lanes(|lanes| {
        lanes
            .values()
            .any(|lane| lane.shared.config.port == config.port)
    }) {
        return Err(ChoshiError::Adb(format!(
            "express port {} is already in use",
            config.port
        )));
    }

    let status = LaneStatus {
        serial: serial.clone(),
        state: LaneState::Connecting,
        port: config.port,
        speed: config.speed,
        ..LaneStatus::default()
    };
    let mut config = config;
    config.serial = serial.clone();
    let shared = Arc::new(Shared {
        config,
        stop: AtomicBool::new(false),
        status: Mutex::new(status.clone()),
        target_kbps: AtomicU32::new(0),
        sharp_frame: Mutex::new(SharpFrameGate::new()),
        writer: Mutex::new(None),
    });
    let worker_shared = shared.clone();
    let worker = thread::Builder::new()
        .name(format!("choshi-lane-{serial}"))
        .spawn(move || worker(worker_shared))?;

    with_lanes(|lanes| {
        lanes.insert(
            serial.clone(),
            Lane {
                shared,
                worker: Some(worker),
            },
        );
    });
    with_last_statuses(|statuses| {
        statuses.insert(serial, status.clone());
    });
    Ok(status)
}

/// Stop one device's reader and drop its published target.
pub fn stop(serial: &str) -> LaneStatus {
    let serial = serial.trim();
    let Some(mut lane) = with_lanes(|lanes| lanes.remove(serial)) else {
        return with_last_statuses(|statuses| statuses.get(serial).cloned()).unwrap_or_default();
    };
    let status = shutdown(&mut lane);
    with_last_statuses(|statuses| {
        statuses.insert(serial.to_owned(), status.clone());
    });
    status
}

pub fn stop_all() -> Vec<LaneStatus> {
    let lanes: Vec<(String, Lane)> = with_lanes(|lanes| lanes.drain().collect());
    let mut statuses = Vec::with_capacity(lanes.len());
    for (serial, mut lane) in lanes {
        let mut status = shutdown(&mut lane);
        status.serial = serial.clone();
        statuses.push(status);
    }
    statuses.sort_by(|left, right| left.serial.cmp(&right.serial));
    with_last_statuses(|last| {
        for status in &statuses {
            last.insert(status.serial.clone(), status.clone());
        }
    });
    statuses
}

fn shutdown(lane: &mut Lane) -> LaneStatus {
    lane.shared.stop.store(true, Ordering::SeqCst);
    if let Some(worker) = lane.worker.take() {
        if worker.join().is_err() {
            log::warn!("choshi lane worker panicked");
        }
    }
    lane.shared.target_kbps.store(0, Ordering::SeqCst);
    lock(&lane.shared.sharp_frame).reset();
    lane.shared.update(|status| {
        status.state = LaneState::Stopped;
        status.target_kbps = 0;
    });
    lane.shared.snapshot()
}

pub fn status_for(serial: &str) -> LaneStatus {
    if let Some(status) = with_lanes(|lanes| lanes.get(serial).map(|lane| lane.shared.snapshot())) {
        return status;
    }
    with_last_statuses(|statuses| statuses.get(serial).cloned()).unwrap_or_default()
}

pub fn status() -> LaneStatus {
    let statuses = statuses();
    statuses
        .iter()
        .find(|status| status.state != LaneState::Stopped)
        .or_else(|| statuses.first())
        .cloned()
        .unwrap_or_default()
}

/// Every known lane, live or last-known, ordered by serial.
pub fn statuses() -> Vec<LaneStatus> {
    let mut merged = with_last_statuses(|statuses| statuses.clone());
    let live: Vec<(String, LaneStatus)> = with_lanes(|lanes| {
        lanes
            .iter()
            .map(|(serial, lane)| (serial.clone(), lane.shared.snapshot()))
            .collect()
    });
    for (serial, status) in live {
        merged.insert(serial, status);
    }
    let mut statuses: Vec<LaneStatus> = merged.into_values().collect();
    statuses.sort_by(|left, right| left.serial.cmp(&right.serial));
    statuses
}

pub fn status_json() -> String {
    let primary = status();
    let sessions = statuses();
    let mut value = match serde_json::to_value(&primary) {
        Ok(value) => value,
        Err(err) => {
            log::error!("failed to serialize express lane status: {err}");
            return r#"{"state":"stopped","last_error":"serialization failed"}"#.to_owned();
        }
    };
    if let Some(object) = value.as_object_mut() {
        object.insert(
            "sessions".to_owned(),
            serde_json::to_value(&sessions).unwrap_or_else(|_| serde_json::json!([])),
        );
        object.insert("device_count".to_owned(), serde_json::json!(sessions.len()));
    }
    value.to_string()
}

pub fn start_json(config: LaneConfig) -> String {
    let serial = config.serial.clone();
    let port = config.port;
    let speed = config.speed;
    match start(config) {
        Ok(status) => serialize(&status),
        Err(err) => serialize(&LaneStatus {
            serial,
            state: LaneState::Stopped,
            port,
            speed,
            last_error: Some(err.to_string()),
            ..LaneStatus::default()
        }),
    }
}

fn serialize(status: &LaneStatus) -> String {
    match serde_json::to_string(status) {
        Ok(json) => json,
        Err(err) => {
            log::error!("failed to serialize express lane status: {err}");
            r#"{"state":"stopped","last_error":"serialization failed"}"#.to_owned()
        }
    }
}

fn worker(shared: Arc<Shared>) {
    let address = SocketAddr::from(([127, 0, 0, 1], shared.config.port));
    while !shared.stop.load(Ordering::SeqCst) {
        match TcpStream::connect_timeout(&address, CONNECT_TIMEOUT) {
            Ok(mut stream) => {
                match stream.try_clone() {
                    Ok(writer) => *lock(&shared.writer) = Some(writer),
                    Err(err) => {
                        shared.update(|status| status.last_error = Some(err.to_string()));
                        sleep_unless_stopped(&shared, RETRY_INTERVAL);
                        continue;
                    }
                }
                let mut writer = lock(&shared.writer);
                let cached = with_control_cache(|cache| cache.get(&shared.config.serial).cloned());
                let mut write_error = None;
                if let Some(payload) = cached {
                    match encode_control(&payload) {
                        Ok(frame) => {
                            if let Some(stream) = writer.as_mut() {
                                if let Err(err) = stream.write_all(&frame) {
                                    *writer = None;
                                    write_error = Some(err.to_string());
                                }
                            }
                        }
                        Err(err) => log::warn!("cached control block is invalid: {err}"),
                    }
                }
                drop(writer);
                if let Some(err) = write_error {
                    shared.update(|status| status.last_error = Some(err));
                }
                shared.update(|status| {
                    status.state = LaneState::Connected;
                    status.last_error = None;
                });
                read_loop(&shared, stream);
                *lock(&shared.writer) = None;
                shared.target_kbps.store(0, Ordering::SeqCst);
                shared.update(|status| {
                    status.state = LaneState::Connecting;
                    status.target_kbps = 0;
                    status.reconnect_count = status.reconnect_count.saturating_add(1);
                });
            }
            Err(err) => {
                shared.update(|status| {
                    status.state = LaneState::Connecting;
                    status.last_error = Some(err.to_string());
                });
            }
        }
        sleep_unless_stopped(&shared, RETRY_INTERVAL);
    }
}

fn read_loop(shared: &Arc<Shared>, mut stream: TcpStream) {
    if let Err(err) = stream.set_nodelay(true) {
        log::warn!("express lane could not set TCP_NODELAY: {err}");
    }
    if let Err(err) = stream.set_read_timeout(Some(READ_POLL)) {
        log::warn!("express lane could not set a read timeout: {err}");
    }

    let mut session = LaneSession::new(shared.config.speed);
    shared
        .target_kbps
        .store(session.target_kbps(), Ordering::SeqCst);
    let mut input = InputDispatch::new();
    let mut input_packets = 0u64;
    let mut input_error_logged = false;
    let mut reader = ExpressFrameReader::default();
    let mut chunk = [0u8; READ_CHUNK];
    let mut last_ack = std::time::Instant::now();

    while !shared.stop.load(Ordering::SeqCst) {
        match stream.read(&mut chunk) {
            Ok(0) => break,
            Ok(count) => {
                let mut moved = false;
                let result = reader.push(&chunk[..count], |frame| match frame {
                    ExpressFrame::Telemetry(_) => {
                        if let Some(target) = session.on_frame(frame) {
                            shared.target_kbps.store(target, Ordering::SeqCst);
                            moved = true;
                        }
                    }
                    ExpressFrame::Input(packet) => {
                        input_packets += 1;
                        lock(&shared.sharp_frame).note_input(std::time::Instant::now());
                        if let Err(err) = input.handle(&packet) {
                            if !input_error_logged {
                                input_error_logged = true;
                                log::warn!("choshi express input injection failed: {err}");
                            }
                        }
                    }
                    ExpressFrame::Panel(panel) => match panel.to_metrics() {
                        Ok(metrics) => {
                            if crate::session::set_panel(&shared.config.serial, metrics).is_none() {
                                log::trace!(
                                    "panel report for unclaimed device {}",
                                    shared.config.serial
                                );
                            }
                        }
                        Err(err) => log::trace!("discarding invalid panel report: {err}"),
                    },
                });
                if let Err(err) = result {
                    // Peers disagree on the protocol; a new connection is the
                    // only way to resynchronise a fixed-size record stream.
                    shared.update(|status| status.last_error = Some(err.to_string()));
                    break;
                }
                if moved {
                    last_ack = std::time::Instant::now();
                }
            }
            Err(err) if matches!(err.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {}
            Err(err) if err.kind() == ErrorKind::Interrupted => {}
            Err(err) => {
                shared.update(|status| status.last_error = Some(err.to_string()));
                break;
            }
        }

        if last_ack.elapsed() > ACK_STALE_AFTER {
            shared.target_kbps.store(0, Ordering::SeqCst);
        }

        shared.update(|status| {
            status.target_kbps = shared.target_kbps.load(Ordering::SeqCst);
            status.telemetry_frames = session.telemetry_frames();
            status.input_packets = input_packets;
        });
    }
    input.release_keys();
    crate::stylus::release_all();
    lock(&shared.sharp_frame).reset();
}

fn sleep_unless_stopped(shared: &Shared, total: Duration) {
    let step = Duration::from_millis(50);
    let mut slept = Duration::ZERO;
    while slept < total && !shared.stop.load(Ordering::SeqCst) {
        thread::sleep(step);
        slept += step;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::input_lane::{
        ExpressInputPacket, ExpressTelemetry, CONTROL_HEADER_LEN, CONTROL_MAGIC, TELEMETRY_KIND,
    };

    fn congested() -> ExpressTelemetry {
        ExpressTelemetry {
            seq: 1,
            rtt_ms: 240,
            queue_delay_ms: 120,
            loss_permille: 40,
        }
    }

    #[test]
    fn telemetry_acks_drive_the_published_target() {
        let start = BitrateController::for_link(UsbLinkSpeed::High).target_kbps();
        let mut session = LaneSession::new(UsbLinkSpeed::High);
        assert_eq!(session.target_kbps(), start);

        let input = ExpressInputPacket::key(0x1E, 0, 1);
        assert_eq!(
            session.on_frame(ExpressFrame::Input(input)),
            None,
            "the desktop never receives input on this lane"
        );
        assert_eq!(session.target_kbps(), start);

        let bytes = congested().encode();
        assert_eq!(bytes[0], TELEMETRY_KIND);
        let mut reader = ExpressFrameReader::default();
        let mut targets = Vec::new();
        reader
            .push(&bytes[..9], |frame| {
                if let Some(target) = session.on_frame(frame) {
                    targets.push(target);
                }
            })
            .expect("split prefix");
        assert!(targets.is_empty());
        reader
            .push(&bytes[9..], |frame| {
                if let Some(target) = session.on_frame(frame) {
                    targets.push(target);
                }
            })
            .expect("split suffix");

        assert_eq!(targets, vec![11_550]);
        assert_eq!(session.target_kbps(), 11_550);
        assert!(targets[0] < start);
        assert_eq!(session.telemetry_frames(), 1);
        assert_eq!(target_kbps(), 0, "no live lane publishes a target");
    }

    fn free_port() -> u16 {
        let listener = std::net::TcpListener::bind((std::net::Ipv4Addr::LOCALHOST, 0))
            .expect("ephemeral port");
        listener.local_addr().expect("address").port()
    }

    fn config(serial: &str, port: u16) -> LaneConfig {
        LaneConfig {
            serial: serial.to_owned(),
            port,
            speed: UsbLinkSpeed::Unknown,
        }
    }

    #[test]
    fn lanes_are_keyed_by_serial_and_stop_independently() {
        let first = start(config("first", free_port())).expect("first lane");
        let second = start(config("second", free_port())).expect("second lane");
        assert_eq!(first.serial, "first");
        assert_eq!(second.serial, "second");
        assert_eq!(first.port, config("first", first.port).port);

        let repeated = start(config("first", first.port)).expect("same lane");
        assert_eq!(repeated.serial, "first");
        assert_eq!(repeated.port, first.port);

        assert!(start(config("third", first.port)).is_err(), "port is owned");

        let listener = std::net::TcpListener::bind((std::net::Ipv4Addr::LOCALHOST, second.port))
            .expect("listen on the second lane port");
        send_control("second", r#"{"gamma":1.2}"#).expect("queue control block");
        let (mut peer, _) = listener.accept().expect("second lane worker connects");
        peer.set_read_timeout(Some(Duration::from_secs(2)))
            .expect("read timeout");
        let mut header = [0u8; CONTROL_HEADER_LEN];
        peer.read_exact(&mut header).expect("control header");
        assert_eq!(&header[..CONTROL_MAGIC.len()], &CONTROL_MAGIC);
        let length = u16::from_le_bytes([header[4], header[5]]) as usize;
        let mut body = vec![0u8; length];
        peer.read_exact(&mut body).expect("control body");
        assert_eq!(String::from_utf8_lossy(&body), r#"{"gamma":1.2}"#);

        let stopped = stop("first");
        assert_eq!(stopped.state, LaneState::Stopped);
        assert_eq!(status_for("first").state, LaneState::Stopped);
        assert_eq!(status_for("second").serial, "second");
        assert_ne!(status_for("second").state, LaneState::Stopped);

        let all = stop_all();
        assert_eq!(all.len(), 1);
        assert_eq!(all[0].serial, "second");
    }
}
