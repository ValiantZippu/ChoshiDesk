//! Tablet end of the express lane.
//!
//! The desktop connects through `adb forward` to this listener. The tablet
//! samples the video path every [`ACK_INTERVAL_MS`] ms and writes one
//! [`ExpressTelemetry`] frame per sample; [`crate::lane`] consumes them and
//! feeds the AIMD controller.
//!
//! The path RTT is read from the express socket itself (`TCP_INFO`), so the
//! measurement covers the same USB transport that carries the video and needs
//! no extra protocol message. The video pipeline reports its own queue delay
//! and drops through [`note_queue_delay_ms`] and [`note_frame`].
//!
//! This module only exists on Android (the tablet) and under `cfg(test)`, so
//! the desktop build never carries it.

use std::{
    collections::{HashMap, VecDeque},
    io::{ErrorKind, Read, Write},
    net::{Ipv4Addr, TcpListener, TcpStream},
    sync::{
        atomic::{AtomicBool, AtomicU32, Ordering},
        Arc, Mutex,
    },
    thread::{self, JoinHandle},
    time::{Duration, Instant},
};

use serde::Serialize;

use crate::{
    bitrate::ACK_INTERVAL_MS,
    input_lane::{ControlReader, ExpressInputPacket, ExpressPanel, ExpressTelemetry},
    panel::PanelMetrics,
    Result,
};

/// How often the accept loop checks the stop flag.
const ACCEPT_POLL: Duration = Duration::from_millis(50);

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TabletLaneConfig {
    /// Lane key. The tablet does not know its ADB serial, so an empty value
    /// resolves to the local device's single lane.
    pub serial: String,
    /// Device port that `adb forward` maps the desktop to.
    pub port: u16,
}

impl Default for TabletLaneConfig {
    fn default() -> Self {
        Self {
            serial: String::new(),
            port: crate::usb_bridge::DEFAULT_INPUT_PORT,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum TabletLaneState {
    Stopped,
    Listening,
    Connected,
}

#[derive(Debug, Clone, Serialize)]
pub struct TabletLaneStatus {
    pub serial: String,
    pub state: TabletLaneState,
    pub port: u16,
    pub telemetry_frames: u64,
    pub connections: u32,
    pub last_error: Option<String>,
}

impl Default for TabletLaneStatus {
    fn default() -> Self {
        Self {
            serial: String::new(),
            state: TabletLaneState::Stopped,
            port: TabletLaneConfig::default().port,
            telemetry_frames: 0,
            connections: 0,
            last_error: None,
        }
    }
}

/// Video-path values the tablet feeds into the next telemetry ACK.
///
/// `queue_delay_ms` is overwritten by every report, while the drop counters are
/// consumed by the sampling loop, so the loop reports the drop rate of its own
/// interval and nothing double-counts. The counters live in the lane, not in a
/// process global, so a second lane cannot corrupt this one's sample.
#[derive(Default)]
struct Feed {
    queue_delay_ms: AtomicU32,
    frames_dropped: AtomicU32,
    frames_received: AtomicU32,
    /// Enqueue instants of the frames still waiting in the client's video queue.
    queue_stamps: Mutex<VecDeque<Instant>>,
}

const MAX_QUEUE_STAMPS: usize = 256;

impl Feed {
    fn queue_delay_ms(&self) -> u16 {
        self.queue_delay_ms
            .load(Ordering::Relaxed)
            .min(u16::MAX as u32) as u16
    }

    fn set_queue_delay_ms(&self, ms: u16) {
        self.queue_delay_ms.store(ms as u32, Ordering::Relaxed);
    }

    fn stamps(&self) -> std::sync::MutexGuard<'_, VecDeque<Instant>> {
        self.queue_stamps
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn note_queued(&self) {
        let mut stamps = self.stamps();
        if stamps.len() >= MAX_QUEUE_STAMPS {
            stamps.pop_front();
        }
        stamps.push_back(Instant::now());
    }

    fn note_dequeued(&self) {
        if let Some(queued) = self.stamps().pop_front() {
            let elapsed = queued.elapsed().as_millis().min(u16::MAX as u128) as u16;
            self.set_queue_delay_ms(elapsed);
        }
    }

    fn note_evicted(&self) {
        self.stamps().pop_front();
    }

    fn note_frame(&self, dropped: bool) {
        self.frames_received.fetch_add(1, Ordering::Relaxed);
        if dropped {
            self.frames_dropped.fetch_add(1, Ordering::Relaxed);
        }
    }

    /// Consumes the counters of the interval that just ended. Loss is reported
    /// in permille and rounded down.
    fn take_sample(&self) -> (u16, u16) {
        let queue_delay_ms = self.queue_delay_ms();
        let received = self.frames_received.swap(0, Ordering::Relaxed);
        let dropped = self.frames_dropped.swap(0, Ordering::Relaxed);
        let loss_permille = if received == 0 {
            0
        } else {
            let permille = dropped.saturating_mul(1000) / received;
            permille.min(u16::MAX as u32) as u16
        };
        (queue_delay_ms, loss_permille)
    }
}

/// The tablet runs one local lane; the local video pipeline reports into it.
fn local_feed() -> Option<Arc<Shared>> {
    with_lanes(|lanes| {
        lanes
            .get("local")
            .or_else(|| lanes.values().next())
            .map(|lane| lane.shared.clone())
    })
}

/// Reports how long a decoded frame waited in the video queue.
pub fn note_queue_delay_ms(ms: u16) {
    if let Some(shared) = local_feed() {
        shared.feed.set_queue_delay_ms(ms);
    }
}

/// Records that a frame entered the client's video queue.
pub fn note_queued() {
    if let Some(shared) = local_feed() {
        shared.feed.note_queued();
    }
}

/// Records that the decode thread took the oldest queued frame.
pub fn note_dequeued() {
    if let Some(shared) = local_feed() {
        shared.feed.note_dequeued();
    }
}

/// Records that the queue was full and the oldest frame was evicted.
pub fn note_evicted() {
    if let Some(shared) = local_feed() {
        shared.feed.note_evicted();
    }
}

/// Records one received video frame and whether it was dropped.
pub fn note_frame(dropped: bool) {
    if let Some(shared) = local_feed() {
        shared.feed.note_frame(dropped);
    }
}

/// The prefix of the kernel's `struct tcp_info` up to `tcpi_rtt`.
///
/// Bionic's `libc` crate does not export `tcp_info`, and the kernel UAPI
/// layout is identical on Android and Linux, so the fields are declared here
/// rather than depending on the crate's per-target definitions.
#[cfg(any(target_os = "android", target_os = "linux"))]
#[repr(C)]
#[allow(dead_code)] // the fields exist to place `rtt` at the kernel's offset
struct TcpInfoPrefix {
    state: u8,
    ca_state: u8,
    retransmits: u8,
    probes: u8,
    backoff: u8,
    options: u8,
    wscale: u8,
    delivery_rate_app_limited: u8,
    rto: u32,
    ato: u32,
    snd_mss: u32,
    rcv_mss: u32,
    unacked: u32,
    sacked: u32,
    lost: u32,
    retrans: u32,
    fackets: u32,
    last_data_sent: u32,
    last_ack_sent: u32,
    last_data_recv: u32,
    last_ack_recv: u32,
    pmtu: u32,
    rcv_ssthresh: u32,
    rtt: u32,
}

#[cfg(any(target_os = "android", target_os = "linux"))]
const _: () = assert!(memoffset::offset_of!(TcpInfoPrefix, rtt) == 68);

/// Smoothed RTT of the express socket, which shares the USB transport with the
/// video. Returns `None` where the kernel does not expose `TCP_INFO`.
#[cfg(any(target_os = "android", target_os = "linux"))]
fn socket_rtt_ms(stream: &TcpStream) -> Option<u16> {
    use std::os::fd::AsRawFd;

    let mut info: TcpInfoPrefix = unsafe { std::mem::zeroed() };
    let mut len = std::mem::size_of::<TcpInfoPrefix>() as libc::socklen_t;
    let rc = unsafe {
        libc::getsockopt(
            stream.as_raw_fd(),
            libc::IPPROTO_TCP,
            libc::TCP_INFO,
            &mut info as *mut TcpInfoPrefix as *mut libc::c_void,
            &mut len,
        )
    };
    if rc != 0 {
        return None;
    }
    // `tcpi_rtt` is microseconds and already smoothed by the kernel.
    let rtt_ms = info.rtt.div_ceil(1000);
    Some(rtt_ms.min(u16::MAX as u32) as u16)
}

#[cfg(not(any(target_os = "android", target_os = "linux")))]
fn socket_rtt_ms(_stream: &TcpStream) -> Option<u16> {
    None
}

struct Shared {
    stop: AtomicBool,
    status: Mutex<TabletLaneStatus>,
    /// The telemetry loop, [`send_input`] and [`send_panel`] all write through
    /// this handle, so two 20-byte records can never interleave on the wire.
    writer: Mutex<Option<TcpStream>>,
    /// Latest panel report, resent when the desktop reconnects.
    last_panel: Mutex<Option<PanelMetrics>>,
    /// Newest desktop-to-tablet control frame, as received JSON.
    control: Mutex<Option<String>>,
    feed: Feed,
}

struct TabletLane {
    shared: Arc<Shared>,
    worker: Option<JoinHandle<()>>,
}

static TABLET: Mutex<Option<HashMap<String, TabletLane>>> = Mutex::new(None);
static LAST_STATUS: Mutex<Option<HashMap<String, TabletLaneStatus>>> = Mutex::new(None);
/// A panel report that arrived before `main_init` started the tablet lane.
static PENDING_PANEL: Mutex<Option<PanelMetrics>> = Mutex::new(None);

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

fn with_lanes<T>(f: impl FnOnce(&mut HashMap<String, TabletLane>) -> T) -> T {
    let mut guard = lock(&TABLET);
    f(guard.get_or_insert_with(HashMap::new))
}

fn with_last_statuses<T>(f: impl FnOnce(&mut HashMap<String, TabletLaneStatus>) -> T) -> T {
    let mut guard = lock(&LAST_STATUS);
    f(guard.get_or_insert_with(HashMap::new))
}

/// The tablet process knows its own identity only as "local"; the desktop's
/// ADB serial keys the same lane on the other end of the cable.
fn lane_key(serial: &str) -> String {
    let serial = serial.trim();
    if serial.is_empty() {
        "local".to_owned()
    } else {
        serial.to_owned()
    }
}

impl Shared {
    fn snapshot(&self) -> TabletLaneStatus {
        lock(&self.status).clone()
    }

    fn update<F: FnOnce(&mut TabletLaneStatus)>(&self, change: F) {
        change(&mut lock(&self.status));
    }
}

/// Binds the express port and starts streaming telemetry.
///
/// The listener is bound before the worker starts, so a port conflict is
/// returned here and a `port` of `0` resolves to the bound ephemeral port in
/// the returned status.
pub fn start(config: TabletLaneConfig) -> Result<TabletLaneStatus> {
    let key = lane_key(&config.serial);
    if let Some(status) = with_lanes(|lanes| lanes.get(&key).map(|lane| lane.shared.snapshot())) {
        return Ok(status);
    }

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, config.port))?;
    listener.set_nonblocking(true)?;
    let port = listener.local_addr()?.port();

    let status = TabletLaneStatus {
        serial: key.clone(),
        state: TabletLaneState::Listening,
        port,
        ..TabletLaneStatus::default()
    };
    // The pending report belongs to this tablet's own display, not to a lane
    // that another device's serial happens to address.
    let pending_panel = if key == "local" {
        lock(&PENDING_PANEL).take()
    } else {
        None
    };
    let shared = Arc::new(Shared {
        stop: AtomicBool::new(false),
        status: Mutex::new(status.clone()),
        writer: Mutex::new(None),
        last_panel: Mutex::new(pending_panel),
        control: Mutex::new(None),
        feed: Feed::default(),
    });
    let worker_shared = shared.clone();
    let worker = thread::Builder::new()
        .name(format!("choshi-tablet-lane-{key}"))
        .spawn(move || run(worker_shared, listener))?;

    with_lanes(|lanes| {
        lanes.insert(
            key.clone(),
            TabletLane {
                shared,
                worker: Some(worker),
            },
        );
    });
    with_last_statuses(|statuses| {
        statuses.insert(key, status.clone());
    });
    Ok(status)
}

pub fn start_json(config: TabletLaneConfig) -> String {
    let serial = lane_key(&config.serial);
    let port = config.port;
    match start(config) {
        Ok(status) => serialize(&status),
        Err(err) => serialize(&TabletLaneStatus {
            serial,
            state: TabletLaneState::Stopped,
            port,
            last_error: Some(err.to_string()),
            ..TabletLaneStatus::default()
        }),
    }
}

/// Stops one listener and disconnects its desktop. An empty serial addresses
/// the tablet's own local lane.
pub fn stop(serial: &str) -> TabletLaneStatus {
    let key = lane_key(serial);
    let Some(mut lane) = with_lanes(|lanes| lanes.remove(&key)) else {
        return with_last_statuses(|statuses| statuses.get(&key).cloned()).unwrap_or_default();
    };
    let status = shutdown(&mut lane);
    with_last_statuses(|statuses| {
        statuses.insert(key, status.clone());
    });
    status
}

pub fn stop_all() -> Vec<TabletLaneStatus> {
    let lanes: Vec<(String, TabletLane)> = with_lanes(|lanes| lanes.drain().collect());
    let mut statuses = Vec::with_capacity(lanes.len());
    for (key, mut lane) in lanes {
        let mut status = shutdown(&mut lane);
        status.serial = key;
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

fn shutdown(lane: &mut TabletLane) -> TabletLaneStatus {
    lane.shared.stop.store(true, Ordering::SeqCst);
    if let Some(worker) = lane.worker.take() {
        if worker.join().is_err() {
            log::warn!("choshi tablet lane worker panicked");
        }
    }
    lane.shared
        .update(|status| status.state = TabletLaneState::Stopped);
    lane.shared.snapshot()
}

pub fn status_for(serial: &str) -> TabletLaneStatus {
    let key = lane_key(serial);
    if let Some(status) = with_lanes(|lanes| lanes.get(&key).map(|lane| lane.shared.snapshot())) {
        return status;
    }
    with_last_statuses(|statuses| statuses.get(&key).cloned()).unwrap_or_default()
}

pub fn status() -> TabletLaneStatus {
    let statuses = statuses();
    statuses
        .iter()
        .find(|status| status.state != TabletLaneState::Stopped)
        .or_else(|| statuses.first())
        .cloned()
        .unwrap_or_default()
}

/// Every known lane, live or last-known, ordered by serial.
pub fn statuses() -> Vec<TabletLaneStatus> {
    let mut merged = with_last_statuses(|statuses| statuses.clone());
    let live: Vec<(String, TabletLaneStatus)> = with_lanes(|lanes| {
        lanes
            .iter()
            .map(|(key, lane)| (key.clone(), lane.shared.snapshot()))
            .collect()
    });
    for (key, status) in live {
        merged.insert(key, status);
    }
    let mut statuses: Vec<TabletLaneStatus> = merged.into_values().collect();
    statuses.sort_by(|left, right| left.serial.cmp(&right.serial));
    statuses
}

pub fn status_json() -> String {
    let primary = status();
    let sessions = statuses();
    let mut value = match serde_json::to_value(&primary) {
        Ok(value) => value,
        Err(err) => {
            log::error!("failed to serialize tablet lane status: {err}");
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

/// Whether the desktop currently holds the express connection.
pub fn is_connected() -> bool {
    status().state == TabletLaneState::Connected
}

/// Newest picture/input settings the desktop sent, or `{}` before the first
/// frame. The Android shader polls this while a session is running.
pub fn control_json() -> String {
    let Some(shared) = local_feed() else {
        return "{}".to_owned();
    };
    let latest = lock(&shared.control).clone();
    latest.unwrap_or_else(|| "{}".to_owned())
}

fn spawn_control_reader(shared: &Arc<Shared>, stream: &TcpStream) {
    let Ok(reader) = stream.try_clone() else {
        log::warn!("choshi tablet lane could not clone the socket for control frames");
        return;
    };
    let control_shared = shared.clone();
    if let Err(err) = thread::Builder::new()
        .name("choshi-control".to_owned())
        .spawn(move || control_loop(control_shared, reader))
    {
        log::warn!("choshi tablet lane could not start the control reader: {err}");
    }
}

/// Reads the reverse direction of the express socket. Nothing else reads it, so
/// a control frame can never interleave with the tablet's own records.
fn control_loop(shared: Arc<Shared>, mut stream: TcpStream) {
    if let Err(err) = stream.set_read_timeout(Some(ACCEPT_POLL)) {
        log::warn!("choshi control reader could not set a read timeout: {err}");
    }
    let mut reader = ControlReader::new();
    let mut chunk = [0u8; 512];
    let mut invalid_logged = false;
    while !shared.stop.load(Ordering::SeqCst) {
        match stream.read(&mut chunk) {
            Ok(0) => break,
            Ok(count) => {
                let result = reader.push(&chunk[..count], |body| {
                    match std::str::from_utf8(body)
                        .ok()
                        .filter(|json| serde_json::from_str::<serde_json::Value>(json).is_ok())
                    {
                        Some(json) => *lock(&shared.control) = Some(json.to_owned()),
                        None => log::warn!("tablet lane ignored a control frame that is not JSON"),
                    }
                });
                if let Err(err) = result {
                    if !invalid_logged {
                        invalid_logged = true;
                        log::warn!("tablet lane dropped a bad control frame: {err}");
                    }
                }
            }
            Err(err) if matches!(err.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {}
            Err(err) => {
                log::trace!("tablet lane control reader stopped: {err}");
                break;
            }
        }
    }
}

/// Writes one express input packet to the desktop, or returns `Ok(false)` when
/// no desktop is connected. A write failure drops the writer; the desktop's
/// reconnect loop takes over from there.
pub fn send_input(packet: &ExpressInputPacket) -> Result<bool> {
    let Some(shared) = local_feed() else {
        return Ok(false);
    };
    write_packet(&shared, &packet.encode())
}

/// Records and sends the panel report. The report is kept when no desktop is
/// connected and resent as the first frame of the next connection.
pub fn send_panel(panel: PanelMetrics) -> Result<bool> {
    send_panel_for("", panel)
}

/// Device-keyed form used by tests and by any future multi-panel tablet host.
pub fn send_panel_for(serial: &str, panel: PanelMetrics) -> Result<bool> {
    let frame = ExpressPanel::from_metrics(&panel)?;
    let key = lane_key(serial);
    let Some(shared) = with_lanes(|lanes| lanes.get(&key).map(|lane| lane.shared.clone())) else {
        *lock(&PENDING_PANEL) = Some(panel);
        return Ok(false);
    };
    *lock(&shared.last_panel) = Some(panel);
    write_packet(&shared, &frame.encode())
}

fn write_packet(shared: &Arc<Shared>, bytes: &[u8]) -> Result<bool> {
    let mut writer = lock(&shared.writer);
    match writer.as_mut() {
        Some(stream) => match stream.write_all(bytes) {
            Ok(()) => Ok(true),
            Err(err) => {
                *writer = None;
                Err(err.into())
            }
        },
        None => Ok(false),
    }
}

fn serialize(status: &TabletLaneStatus) -> String {
    match serde_json::to_string(status) {
        Ok(json) => json,
        Err(err) => {
            log::error!("failed to serialize tablet lane status: {err}");
            r#"{"state":"stopped","last_error":"serialization failed"}"#.to_owned()
        }
    }
}

fn run(shared: Arc<Shared>, listener: TcpListener) {
    while !shared.stop.load(Ordering::SeqCst) {
        match listener.accept() {
            Ok((stream, _addr)) => {
                match stream.try_clone() {
                    Ok(writer) => *lock(&shared.writer) = Some(writer),
                    Err(err) => {
                        shared.update(|status| status.last_error = Some(err.to_string()));
                        continue;
                    }
                }
                shared.update(|status| {
                    status.state = TabletLaneState::Connected;
                    status.connections = status.connections.saturating_add(1);
                    status.last_error = None;
                });
                let last_panel = lock(&shared.last_panel).clone();
                if let Some(panel) = last_panel {
                    match ExpressPanel::from_metrics(&panel) {
                        Ok(frame) => {
                            if let Err(err) = write_packet(&shared, &frame.encode()) {
                                shared.update(|status| status.last_error = Some(err.to_string()));
                                *lock(&shared.writer) = None;
                                shared.update(|status| status.state = TabletLaneState::Listening);
                                continue;
                            }
                        }
                        Err(err) => log::warn!("stored panel report is invalid: {err}"),
                    }
                }
                spawn_control_reader(&shared, &stream);
                stream_telemetry(&shared, &stream);
                *lock(&shared.writer) = None;
                shared.update(|status| status.state = TabletLaneState::Listening);
            }
            Err(err) if err.kind() == std::io::ErrorKind::WouldBlock => {}
            Err(err) => shared.update(|status| status.last_error = Some(err.to_string())),
        }
        thread::sleep(ACCEPT_POLL);
    }
}

fn stream_telemetry(shared: &Arc<Shared>, stream: &TcpStream) {
    if let Err(err) = stream.set_nodelay(true) {
        log::warn!("choshi tablet lane could not set TCP_NODELAY: {err}");
    }

    let interval = Duration::from_millis(ACK_INTERVAL_MS as u64);
    let mut seq = 0u16;
    let mut next = Instant::now();
    while !shared.stop.load(Ordering::SeqCst) {
        let (queue_delay_ms, loss_permille) = shared.feed.take_sample();
        let telemetry = ExpressTelemetry {
            seq,
            rtt_ms: socket_rtt_ms(stream).unwrap_or(0),
            queue_delay_ms,
            loss_permille,
        };
        let write_result = match lock(&shared.writer).as_mut() {
            Some(writer) => writer.write_all(&telemetry.encode()),
            None => break,
        };
        if let Err(err) = write_result {
            shared.update(|status| status.last_error = Some(err.to_string()));
            break;
        }
        seq = seq.wrapping_add(1);
        shared.update(|status| {
            status.telemetry_frames = status.telemetry_frames.saturating_add(1);
        });

        next += interval;
        let now = Instant::now();
        if next > now {
            thread::sleep(next - now);
        } else {
            // A stalled write must not make the loop burst to catch up.
            next = now;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::input_lane::{
        decode_express, ExpressFrame, ExpressInputPacket, InputKind, TELEMETRY_KIND,
    };
    use std::io::Read;
    use std::net::TcpStream as Client;

    fn read_frame(stream: &mut Client) -> ExpressFrame {
        let mut frame = [0u8; 20];
        stream.read_exact(&mut frame).expect("express frame");
        decode_express(&frame).expect("valid frame")
    }

    fn read_telemetry(stream: &mut Client) -> ExpressTelemetry {
        let mut frame = [0u8; 20];
        stream.read_exact(&mut frame).expect("telemetry frame");
        assert_eq!(frame[0], TELEMETRY_KIND);
        match decode_express(&frame).expect("valid frame") {
            ExpressFrame::Telemetry(telemetry) => telemetry,
            other => panic!("expected telemetry, got {other:?}"),
        }
    }

    fn panel(rotation: u16) -> PanelMetrics {
        PanelMetrics {
            width_px: 2400,
            height_px: 1080,
            density_dpi: 420,
            rotation,
            is_foldable: true,
            fold_state: Some("half_opened".to_owned()),
        }
    }

    #[test]
    fn lane_streams_one_telemetry_ack_per_interval() {
        let initial_panel = panel(0);
        assert!(
            !send_panel(initial_panel.clone()).expect("queue panel report"),
            "a report that arrives before the lane starts is kept"
        );

        let bound = start(TabletLaneConfig {
            serial: String::new(),
            port: 0,
        })
        .expect("bind ephemeral port");
        assert_eq!(bound.state, TabletLaneState::Listening);

        // `start` clears the feed, so the first interval is reported here.
        note_queued();
        std::thread::sleep(Duration::from_millis(20));
        note_dequeued();
        for _ in 0..4 {
            note_frame(false);
        }
        note_frame(true);

        let address = std::net::SocketAddr::from((Ipv4Addr::LOCALHOST, bound.port));
        let mut client =
            Client::connect_timeout(&address, Duration::from_secs(2)).expect("desktop connects");
        for _ in 0..20 {
            if is_connected() {
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        assert!(is_connected(), "the lane reports the desktop connection");
        client
            .set_read_timeout(Some(Duration::from_secs(2)))
            .expect("read timeout");

        match read_frame(&mut client) {
            ExpressFrame::Panel(reported) => assert_eq!(
                reported.to_metrics().expect("panel metrics"),
                initial_panel,
                "the first frame describes the panel"
            ),
            other => panic!("expected the panel report, got {other:?}"),
        }

        let first = read_telemetry(&mut client);
        let (seq, queue_delay_ms, loss_permille) =
            (first.seq, first.queue_delay_ms, first.loss_permille);
        assert_eq!(seq, 0);
        assert!(
            queue_delay_ms >= 10,
            "enqueue-to-decode time must be reported: {queue_delay_ms}"
        );
        assert_eq!(loss_permille, 200);
        let first_queue_delay = queue_delay_ms;

        let second = read_telemetry(&mut client);
        let (seq, queue_delay_ms, loss_permille) =
            (second.seq, second.queue_delay_ms, second.loss_permille);
        assert_eq!(seq, 1);
        assert_eq!(
            queue_delay_ms, first_queue_delay,
            "queue delay holds until replaced"
        );
        assert_eq!(loss_permille, 0, "no frame arrived in this interval");

        let pen = ExpressInputPacket::pen(1, 77, 88, 4096, 0, 0, 0, 0, 5);
        assert!(send_input(&pen).expect("write input"));
        let mut injected = None;
        for _ in 0..5 {
            let mut frame = [0u8; 20];
            client.read_exact(&mut frame).expect("input frame");
            if let ExpressFrame::Input(decoded) = decode_express(&frame).expect("valid frame") {
                injected = Some(decoded);
                break;
            }
        }
        let injected = injected.expect("the desktop receives the input packet");
        let (kind, x, y) = (injected.kind, injected.x, injected.y);
        assert_eq!(kind, InputKind::Pen);
        assert_eq!((x, y), (77, 88));

        let rotated = panel(90);
        assert!(
            send_panel(rotated.clone()).expect("send panel report"),
            "a connected lane writes immediately"
        );
        let mut updated = None;
        for _ in 0..20 {
            if let ExpressFrame::Panel(reported) = read_frame(&mut client) {
                updated = Some(reported.to_metrics().expect("panel metrics"));
                break;
            }
        }
        assert_eq!(updated, Some(rotated), "rotation updates mid-session");

        let stopped = stop("");
        assert_eq!(stopped.state, TabletLaneState::Stopped);
        assert!(!is_connected(), "a stopped lane is not connected");
    }

    #[test]
    fn desktop_control_frame_reaches_the_tablet() {
        let serial = "control-frame-device";
        let bound = start(TabletLaneConfig {
            serial: serial.to_owned(),
            port: 0,
        })
        .expect("bind ephemeral port");
        let address = std::net::SocketAddr::from((Ipv4Addr::LOCALHOST, bound.port));
        let mut client =
            Client::connect_timeout(&address, Duration::from_secs(2)).expect("desktop connects");
        client
            .write_all(&crate::input_lane::encode_control(r#"{"sharpness":0.75}"#).expect("frame"))
            .expect("control frame");

        let mut latest = String::new();
        for _ in 0..50 {
            latest = with_lanes(|lanes| {
                lanes
                    .get(serial)
                    .and_then(|lane| lock(&lane.shared.control).clone())
                    .unwrap_or_default()
            });
            if !latest.is_empty() {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        assert_eq!(latest, r#"{"sharpness":0.75}"#);
        stop(serial);
    }
}
