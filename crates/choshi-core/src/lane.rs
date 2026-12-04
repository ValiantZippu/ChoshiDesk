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
    io::{ErrorKind, Read},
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
    input_lane::{ExpressFrame, ExpressFrameReader},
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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LaneConfig {
    /// Local port that `adb forward` maps to the tablet's listener.
    pub port: u16,
    pub speed: UsbLinkSpeed,
}

impl Default for LaneConfig {
    fn default() -> Self {
        Self {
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
}

struct Lane {
    shared: Arc<Shared>,
    worker: Option<JoinHandle<()>>,
}

static LANE: Mutex<Option<Lane>> = Mutex::new(None);
static LAST_STATUS: Mutex<Option<LaneStatus>> = Mutex::new(None);
static TARGET_KBPS: AtomicU32 = AtomicU32::new(0);
static SHARP_FRAME: Mutex<SharpFrameGate> = Mutex::new(SharpFrameGate::new());

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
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
        let controller = BitrateController::for_link(speed);
        TARGET_KBPS.store(controller.target_kbps(), Ordering::SeqCst);
        Self {
            controller,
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
        let target = self.controller.on_telemetry(telemetry.into());
        TARGET_KBPS.store(target, Ordering::SeqCst);
        Some(target)
    }

    pub fn telemetry_frames(&self) -> u64 {
        self.telemetry_frames
    }
}

/// Target the encoder should respect right now, or `0` when no telemetry has
/// arrived on a live lane.
pub fn target_kbps() -> u32 {
    TARGET_KBPS.load(Ordering::SeqCst)
}

/// Returns `true` once per input pause, after [`crate::sharp_frame::IDLE_AFTER`]
/// of silence. The video service answers it with one static refinement pass.
pub fn take_sharp_frame_request() -> bool {
    lock(&SHARP_FRAME).poll(std::time::Instant::now())
}

pub fn start(config: LaneConfig) -> Result<LaneStatus> {
    if config.port == 0 {
        return Err(ChoshiError::Adb("express lane port is zero".to_owned()));
    }

    let mut guard = lock(&LANE);
    if let Some(lane) = guard.as_ref() {
        return Ok(lane.shared.snapshot());
    }

    let status = LaneStatus {
        state: LaneState::Connecting,
        port: config.port,
        speed: config.speed,
        ..LaneStatus::default()
    };
    let shared = Arc::new(Shared {
        config,
        stop: AtomicBool::new(false),
        status: Mutex::new(status.clone()),
    });
    let worker_shared = shared.clone();
    let worker = thread::Builder::new()
        .name("choshi-lane".to_owned())
        .spawn(move || worker(worker_shared))?;

    *guard = Some(Lane {
        shared,
        worker: Some(worker),
    });
    *lock(&LAST_STATUS) = Some(status.clone());
    Ok(status)
}

/// Stop the reader and drop the published target.
pub fn stop() -> LaneStatus {
    let lane = lock(&LANE).take();
    let status = match lane {
        Some(mut lane) => {
            lane.shared.stop.store(true, Ordering::SeqCst);
            if let Some(worker) = lane.worker.take() {
                if worker.join().is_err() {
                    log::warn!("choshi lane worker panicked");
                }
            }
            lane.shared.update(|status| {
                status.state = LaneState::Stopped;
                status.target_kbps = 0;
            });
            lane.shared.snapshot()
        }
        None => lock(&LAST_STATUS).clone().unwrap_or_default(),
    };
    TARGET_KBPS.store(0, Ordering::SeqCst);
    lock(&SHARP_FRAME).reset();
    *lock(&LAST_STATUS) = Some(status.clone());
    status
}

pub fn status() -> LaneStatus {
    if let Some(lane) = lock(&LANE).as_ref() {
        return lane.shared.snapshot();
    }
    lock(&LAST_STATUS).clone().unwrap_or_default()
}

pub fn status_json() -> String {
    serialize(&status())
}

pub fn start_json(config: LaneConfig) -> String {
    match start(config) {
        Ok(status) => serialize(&status),
        Err(err) => serialize(&LaneStatus {
            state: LaneState::Stopped,
            port: config.port,
            speed: config.speed,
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
            Ok(stream) => {
                shared.update(|status| {
                    status.state = LaneState::Connected;
                    status.last_error = None;
                });
                read_loop(&shared, stream);
                TARGET_KBPS.store(0, Ordering::SeqCst);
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
                        if session.on_frame(frame).is_some() {
                            moved = true;
                        }
                    }
                    ExpressFrame::Input(packet) => {
                        input_packets += 1;
                        lock(&SHARP_FRAME).note_input(std::time::Instant::now());
                        if let Err(err) = input.handle(&packet) {
                            if !input_error_logged {
                                input_error_logged = true;
                                log::warn!("choshi express input injection failed: {err}");
                            }
                        }
                    }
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
            TARGET_KBPS.store(0, Ordering::SeqCst);
        }

        shared.update(|status| {
            status.target_kbps = TARGET_KBPS.load(Ordering::SeqCst);
            status.telemetry_frames = session.telemetry_frames();
            status.input_packets = input_packets;
        });
    }
    input.release_keys();
    crate::stylus::release_all();
    lock(&SHARP_FRAME).reset();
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
    use crate::input_lane::{ExpressInputPacket, ExpressTelemetry, TELEMETRY_KIND};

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
        assert_eq!(target_kbps(), start);

        let input = ExpressInputPacket::key(0x1E, 0, 1);
        assert_eq!(
            session.on_frame(ExpressFrame::Input(input)),
            None,
            "the desktop never receives input on this lane"
        );
        assert_eq!(target_kbps(), start);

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
        assert_eq!(target_kbps(), 11_550);
        assert!(targets[0] < start);
        assert_eq!(session.telemetry_frames(), 1);
    }
}
