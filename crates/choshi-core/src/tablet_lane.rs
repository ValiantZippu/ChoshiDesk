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
    collections::VecDeque,
    io::Write,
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
    input_lane::{ExpressInputPacket, ExpressTelemetry},
    Result,
};

/// How often the accept loop checks the stop flag.
const ACCEPT_POLL: Duration = Duration::from_millis(50);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TabletLaneConfig {
    /// Device port that `adb forward` maps the desktop to.
    pub port: u16,
}

impl Default for TabletLaneConfig {
    fn default() -> Self {
        Self {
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
    pub state: TabletLaneState,
    pub port: u16,
    pub telemetry_frames: u64,
    pub connections: u32,
    pub last_error: Option<String>,
}

impl Default for TabletLaneStatus {
    fn default() -> Self {
        Self {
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
/// `QUEUE_DELAY_MS` is overwritten by every report, while the drop counters are
/// consumed by the sampling loop, so the loop reports the drop rate of its own
/// interval and nothing double-counts.
static QUEUE_DELAY_MS: AtomicU32 = AtomicU32::new(0);
static FRAMES_DROPPED: AtomicU32 = AtomicU32::new(0);
static FRAMES_RECEIVED: AtomicU32 = AtomicU32::new(0);
/// Enqueue instants of the frames still waiting in the client's video queue.
static QUEUE_STAMPS: Mutex<VecDeque<Instant>> = Mutex::new(VecDeque::new());
const MAX_QUEUE_STAMPS: usize = 256;

/// Reports how long a decoded frame waited in the video queue.
pub fn note_queue_delay_ms(ms: u16) {
    QUEUE_DELAY_MS.store(ms as u32, Ordering::Relaxed);
}

fn queue_stamps() -> std::sync::MutexGuard<'static, VecDeque<Instant>> {
    QUEUE_STAMPS
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// Records that a frame entered the client's video queue.
pub fn note_queued() {
    let mut stamps = queue_stamps();
    if stamps.len() >= MAX_QUEUE_STAMPS {
        stamps.pop_front();
    }
    stamps.push_back(Instant::now());
}

/// Records that the decode thread took the oldest queued frame.
pub fn note_dequeued() {
    if let Some(queued) = queue_stamps().pop_front() {
        let elapsed = queued.elapsed().as_millis().min(u16::MAX as u128) as u16;
        note_queue_delay_ms(elapsed);
    }
}

/// Records that the queue was full and the oldest frame was evicted.
pub fn note_evicted() {
    queue_stamps().pop_front();
}

/// Records one received video frame and whether it was dropped.
pub fn note_frame(dropped: bool) {
    FRAMES_RECEIVED.fetch_add(1, Ordering::Relaxed);
    if dropped {
        FRAMES_DROPPED.fetch_add(1, Ordering::Relaxed);
    }
}

fn reset_feed() {
    QUEUE_DELAY_MS.store(0, Ordering::Relaxed);
    FRAMES_DROPPED.store(0, Ordering::Relaxed);
    FRAMES_RECEIVED.store(0, Ordering::Relaxed);
    queue_stamps().clear();
}

/// Consumes the counters of the interval that just ended. Loss is reported in
/// permille and rounded to the nearest point.
fn take_feed_sample() -> (u16, u16) {
    let queue_delay_ms = QUEUE_DELAY_MS.load(Ordering::Relaxed).min(u16::MAX as u32) as u16;
    let received = FRAMES_RECEIVED.swap(0, Ordering::Relaxed);
    let dropped = FRAMES_DROPPED.swap(0, Ordering::Relaxed);
    let loss_permille = if received == 0 {
        0
    } else {
        let permille = dropped.saturating_mul(1000) / received;
        permille.min(u16::MAX as u32) as u16
    };
    (queue_delay_ms, loss_permille)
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
    /// Both the telemetry loop and [`send_input`] write through this handle, so
    /// two 20-byte records can never interleave on the wire.
    writer: Mutex<Option<TcpStream>>,
}

struct TabletLane {
    shared: Arc<Shared>,
    worker: Option<JoinHandle<()>>,
}

static TABLET: Mutex<Option<TabletLane>> = Mutex::new(None);
static LAST_STATUS: Mutex<Option<TabletLaneStatus>> = Mutex::new(None);

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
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
    let mut guard = lock(&TABLET);
    if let Some(lane) = guard.as_ref() {
        return Ok(lane.shared.snapshot());
    }

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, config.port))?;
    listener.set_nonblocking(true)?;
    let port = listener.local_addr()?.port();

    reset_feed();
    let status = TabletLaneStatus {
        state: TabletLaneState::Listening,
        port,
        ..TabletLaneStatus::default()
    };
    let shared = Arc::new(Shared {
        stop: AtomicBool::new(false),
        status: Mutex::new(status.clone()),
        writer: Mutex::new(None),
    });
    let worker_shared = shared.clone();
    let worker = thread::Builder::new()
        .name("choshi-tablet-lane".to_owned())
        .spawn(move || run(worker_shared, listener))?;

    *guard = Some(TabletLane {
        shared,
        worker: Some(worker),
    });
    *lock(&LAST_STATUS) = Some(status.clone());
    Ok(status)
}

pub fn start_json(config: TabletLaneConfig) -> String {
    match start(config) {
        Ok(status) => serialize(&status),
        Err(err) => serialize(&TabletLaneStatus {
            state: TabletLaneState::Stopped,
            port: config.port,
            last_error: Some(err.to_string()),
            ..TabletLaneStatus::default()
        }),
    }
}

/// Stops the listener and disconnects the desktop.
pub fn stop() -> TabletLaneStatus {
    let lane = lock(&TABLET).take();
    let status = match lane {
        Some(mut lane) => {
            lane.shared.stop.store(true, Ordering::SeqCst);
            if let Some(worker) = lane.worker.take() {
                if worker.join().is_err() {
                    log::warn!("choshi tablet lane worker panicked");
                }
            }
            lane.shared.update(|status| status.state = TabletLaneState::Stopped);
            lane.shared.snapshot()
        }
        None => lock(&LAST_STATUS).clone().unwrap_or_default(),
    };
    *lock(&LAST_STATUS) = Some(status.clone());
    status
}

pub fn status() -> TabletLaneStatus {
    if let Some(lane) = lock(&TABLET).as_ref() {
        return lane.shared.snapshot();
    }
    lock(&LAST_STATUS).clone().unwrap_or_default()
}

pub fn status_json() -> String {
    serialize(&status())
}

/// Whether the desktop currently holds the express connection.
pub fn is_connected() -> bool {
    status().state == TabletLaneState::Connected
}

/// Writes one express input packet to the desktop, or returns `Ok(false)` when
/// no desktop is connected. A write failure drops the writer; the desktop's
/// reconnect loop takes over from there.
pub fn send_input(packet: &ExpressInputPacket) -> Result<bool> {
    let shared = {
        let lane = lock(&TABLET);
        match lane.as_ref() {
            Some(lane) => lane.shared.clone(),
            None => return Ok(false),
        }
    };
    let mut writer = lock(&shared.writer);
    match writer.as_mut() {
        Some(stream) => match stream.write_all(&packet.encode()) {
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
        let (queue_delay_ms, loss_permille) = take_feed_sample();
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
    use crate::input_lane::{decode_express, ExpressFrame, ExpressInputPacket, InputKind, TELEMETRY_KIND};
    use std::io::Read;
    use std::net::TcpStream as Client;

    fn read_telemetry(stream: &mut Client) -> ExpressTelemetry {
        let mut frame = [0u8; 20];
        stream.read_exact(&mut frame).expect("telemetry frame");
        assert_eq!(frame[0], TELEMETRY_KIND);
        match decode_express(&frame).expect("valid frame") {
            ExpressFrame::Telemetry(telemetry) => telemetry,
            other => panic!("expected telemetry, got {other:?}"),
        }
    }

    #[test]
    fn lane_streams_one_telemetry_ack_per_interval() {
        let bound = start(TabletLaneConfig { port: 0 }).expect("bind ephemeral port");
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
        let mut client = Client::connect_timeout(&address, Duration::from_secs(2))
            .expect("desktop connects");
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

        let stopped = stop();
        assert_eq!(stopped.state, TabletLaneState::Stopped);
        assert!(!is_connected(), "a stopped lane is not connected");
    }
}
