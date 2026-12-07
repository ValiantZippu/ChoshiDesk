//! Express input lane.
//!
//! Stylus, multi-touch and USB-hub HID traffic travels on a dedicated
//! `TCP_NODELAY` socket so it never queues behind a video keyframe. Every
//! message is exactly [`EXPRESS_PACKET_LEN`] bytes on the wire, in little
//! endian order, so the receiver can parse a packet without a length prefix.
//!
//! The tablet samples its inbound video queue, the path RTT and the drop rate
//! every [`crate::bitrate::ACK_INTERVAL_MS`] ms and returns one telemetry frame
//! over the same `adb` USB transport that carries the video. Telemetry and the
//! panel report share the 20-byte record but use their own kind bytes
//! ([`TELEMETRY_KIND`] and [`PANEL_KIND`]); [`decode_express`] dispatches input,
//! telemetry and panel frames onto [`ExpressFrame`].

use crate::{panel::PanelMetrics, ChoshiError, Result};

/// Wire size of one express input packet.
pub const EXPRESS_PACKET_LEN: usize = 20;

/// ASCII magic that opens every desktop-to-tablet control frame. Input,
/// telemetry and panel records are fixed 20-byte frames, so the four-byte
/// magic cannot be mistaken for one of them.
pub const CONTROL_MAGIC: [u8; 4] = *b"CSH1";
/// Prefix of a control frame: magic plus a little-endian payload length.
pub const CONTROL_HEADER_LEN: usize = CONTROL_MAGIC.len() + 2;
/// Largest accepted control payload; the picture/input block is ~250 bytes.
pub const CONTROL_MAX_LEN: usize = 4096;

/// Frames a JSON settings block for the tablet. The header is the only framing
/// the express lane needs in this direction.
pub fn encode_control(payload: &str) -> Result<Vec<u8>> {
    let body = payload.as_bytes();
    if body.len() > CONTROL_MAX_LEN {
        return Err(ChoshiError::InvalidControl(format!(
            "payload is {} bytes, limit is {CONTROL_MAX_LEN}",
            body.len()
        )));
    }
    let mut frame = Vec::with_capacity(CONTROL_HEADER_LEN + body.len());
    frame.extend_from_slice(&CONTROL_MAGIC);
    frame.extend_from_slice(&(body.len() as u16).to_le_bytes());
    frame.extend_from_slice(body);
    Ok(frame)
}

/// Reassembles control frames from arbitrary socket reads. The tablet lane's
/// reader owns one instance for the life of a connection.
#[derive(Default)]
pub struct ControlReader {
    buffer: Vec<u8>,
}

impl ControlReader {
    pub fn new() -> Self {
        Self::default()
    }

    /// Consumes whatever arrived and hands each complete payload to `on_frame`.
    pub fn push(&mut self, chunk: &[u8], mut on_frame: impl FnMut(&[u8])) -> Result<()> {
        self.buffer.extend_from_slice(chunk);
        loop {
            if self.buffer.len() < CONTROL_HEADER_LEN {
                return Ok(());
            }
            if self.buffer[..CONTROL_MAGIC.len()] != CONTROL_MAGIC {
                self.buffer.clear();
                return Err(ChoshiError::InvalidControl(
                    "frame does not start with CSH1".to_owned(),
                ));
            }
            let declared = u16::from_le_bytes([self.buffer[4], self.buffer[5]]) as usize;
            if declared > CONTROL_MAX_LEN {
                self.buffer.clear();
                return Err(ChoshiError::InvalidControl(format!(
                    "payload of {declared} bytes exceeds {CONTROL_MAX_LEN}"
                )));
            }
            let total = CONTROL_HEADER_LEN + declared;
            if self.buffer.len() < total {
                return Ok(());
            }
            let body = self.buffer[CONTROL_HEADER_LEN..total].to_vec();
            self.buffer.drain(..total);
            on_frame(&body);
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum InputKind {
    Pen = 0,
    Touch = 1,
    Mouse = 2,
    Key = 3,
}

impl InputKind {
    pub fn from_u8(value: u8) -> Option<Self> {
        match value {
            0 => Some(Self::Pen),
            1 => Some(Self::Touch),
            2 => Some(Self::Mouse),
            3 => Some(Self::Key),
            _ => None,
        }
    }
}

/// Bit layout of the `buttons` field.
pub mod buttons {
    pub const LEFT: u8 = 1 << 0;
    pub const RIGHT: u8 = 1 << 1;
    pub const MIDDLE: u8 = 1 << 2;
    /// Pen barrel button.
    pub const BARREL: u8 = 1 << 3;
    /// Pen eraser tip / inverted stylus.
    pub const ERASER: u8 = 1 << 4;
}

/// Bit layout of the `flags` field.
pub mod flags {
    /// Pointer is in range but not touching the surface (hover).
    pub const HOVER: u8 = 1 << 0;
    /// Pointer just entered contact (touch down / pen down).
    pub const CONTACT_BEGIN: u8 = 1 << 1;
    /// Pointer just left contact (touch up / pen up).
    pub const CONTACT_END: u8 = 1 << 2;
    /// Key or mouse button event is a release.
    pub const RELEASE: u8 = 1 << 3;
    /// Key event carries an extended scancode.
    pub const EXTENDED: u8 = 1 << 4;
    /// Mouse event carries a vertical wheel delta.
    pub const WHEEL: u8 = 1 << 5;
    /// Mouse event carries a horizontal wheel delta.
    pub const HWHEEL: u8 = 1 << 6;
    /// Mouse event carries an absolute position in `x`/`y` instead of deltas.
    /// The wired second screen maps tablet pixels directly onto its display.
    pub const ABSOLUTE: u8 = 1 << 7;
}

/// One 20-byte express input packet.
///
/// `x`/`y` are tablet pixels for pen and touch, and relative deltas are in
/// `delta_x`/`delta_y` for hub mice. `pressure` is the native 4096-level
/// tablet value; the Windows injector scales it to the 1024-level pen API.
#[repr(C, packed)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ExpressInputPacket {
    pub kind: InputKind,
    pub flags: u8,
    pub pointer_id: u8,
    pub buttons: u8,
    pub x: u16,
    pub y: u16,
    pub pressure: u16,
    pub tilt_x: i8,
    pub tilt_y: i8,
    pub delta_x: i16,
    pub delta_y: i16,
    pub scan_code: u16,
    pub timestamp_ms: u16,
}

const _: () = assert!(std::mem::size_of::<ExpressInputPacket>() == EXPRESS_PACKET_LEN);

fn le_u16(bytes: &[u8], at: usize) -> u16 {
    u16::from_le_bytes([bytes[at], bytes[at + 1]])
}

impl ExpressInputPacket {
    pub const WIRE_LEN: usize = EXPRESS_PACKET_LEN;

    pub fn encode(&self) -> [u8; Self::WIRE_LEN] {
        let mut out = [0u8; Self::WIRE_LEN];
        out[0] = self.kind as u8;
        out[1] = self.flags;
        out[2] = self.pointer_id;
        out[3] = self.buttons;
        out[4..6].copy_from_slice(&self.x.to_le_bytes());
        out[6..8].copy_from_slice(&self.y.to_le_bytes());
        out[8..10].copy_from_slice(&self.pressure.to_le_bytes());
        out[10] = self.tilt_x as u8;
        out[11] = self.tilt_y as u8;
        out[12..14].copy_from_slice(&self.delta_x.to_le_bytes());
        out[14..16].copy_from_slice(&self.delta_y.to_le_bytes());
        out[16..18].copy_from_slice(&self.scan_code.to_le_bytes());
        out[18..20].copy_from_slice(&self.timestamp_ms.to_le_bytes());
        out
    }

    pub fn decode(bytes: &[u8]) -> Result<Self> {
        if bytes.len() != Self::WIRE_LEN {
            return Err(ChoshiError::InvalidPacket);
        }
        let kind = InputKind::from_u8(bytes[0]).ok_or(ChoshiError::InvalidPacket)?;
        Ok(Self {
            kind,
            flags: bytes[1],
            pointer_id: bytes[2],
            buttons: bytes[3],
            x: le_u16(bytes, 4),
            y: le_u16(bytes, 6),
            pressure: le_u16(bytes, 8),
            tilt_x: bytes[10] as i8,
            tilt_y: bytes[11] as i8,
            delta_x: le_u16(bytes, 12) as i16,
            delta_y: le_u16(bytes, 14) as i16,
            scan_code: le_u16(bytes, 16),
            timestamp_ms: le_u16(bytes, 18),
        })
    }

    pub fn pen(
        pointer_id: u8,
        x: u16,
        y: u16,
        pressure: u16,
        tilt_x: i8,
        tilt_y: i8,
        flags: u8,
        buttons: u8,
        timestamp_ms: u16,
    ) -> Self {
        Self {
            kind: InputKind::Pen,
            flags,
            pointer_id,
            buttons,
            x,
            y,
            pressure,
            tilt_x,
            tilt_y,
            delta_x: 0,
            delta_y: 0,
            scan_code: 0,
            timestamp_ms,
        }
    }

    pub fn touch(
        pointer_id: u8,
        x: u16,
        y: u16,
        pressure: u16,
        flags: u8,
        timestamp_ms: u16,
    ) -> Self {
        Self {
            kind: InputKind::Touch,
            flags,
            pointer_id,
            buttons: 0,
            x,
            y,
            pressure,
            tilt_x: 0,
            tilt_y: 0,
            delta_x: 0,
            delta_y: 0,
            scan_code: 0,
            timestamp_ms,
        }
    }

    pub fn mouse(delta_x: i16, delta_y: i16, buttons: u8, flags: u8, timestamp_ms: u16) -> Self {
        Self {
            kind: InputKind::Mouse,
            flags,
            pointer_id: 0,
            buttons,
            x: 0,
            y: 0,
            pressure: 0,
            tilt_x: 0,
            tilt_y: 0,
            delta_x,
            delta_y,
            scan_code: 0,
            timestamp_ms,
        }
    }

    pub fn key(scan_code: u16, flags: u8, timestamp_ms: u16) -> Self {
        Self {
            kind: InputKind::Key,
            flags,
            pointer_id: 0,
            buttons: 0,
            x: 0,
            y: 0,
            pressure: 0,
            tilt_x: 0,
            tilt_y: 0,
            delta_x: 0,
            delta_y: 0,
            scan_code,
            timestamp_ms,
        }
    }
}

/// Kind byte of one telemetry ACK. `InputKind` values 0-3 are unchanged, so an
/// existing receiver still rejects the new frame as unknown.
pub const TELEMETRY_KIND: u8 = 4;

/// One 20-byte telemetry ACK, sent by the tablet every
/// [`crate::bitrate::ACK_INTERVAL_MS`] ms.
///
/// `rtt_ms` is the path round trip measured on the express socket itself,
/// `queue_delay_ms` is the video socket's queue growth above the path and
/// `loss_permille` is the drop rate since the previous ACK. The remaining
/// bytes are reserved and stay zero, so a future field does not change the
/// record size.
#[repr(C, packed)]
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ExpressTelemetry {
    pub seq: u16,
    pub rtt_ms: u16,
    pub queue_delay_ms: u16,
    pub loss_permille: u16,
}

impl ExpressTelemetry {
    pub const WIRE_LEN: usize = EXPRESS_PACKET_LEN;

    pub fn encode(&self) -> [u8; Self::WIRE_LEN] {
        let mut out = [0u8; Self::WIRE_LEN];
        out[0] = TELEMETRY_KIND;
        out[1..3].copy_from_slice(&self.seq.to_le_bytes());
        out[3..5].copy_from_slice(&self.rtt_ms.to_le_bytes());
        out[5..7].copy_from_slice(&self.queue_delay_ms.to_le_bytes());
        out[7..9].copy_from_slice(&self.loss_permille.to_le_bytes());
        out
    }

    pub fn decode(bytes: &[u8]) -> Result<Self> {
        if bytes.len() != Self::WIRE_LEN || bytes[0] != TELEMETRY_KIND {
            return Err(ChoshiError::InvalidPacket);
        }
        Ok(Self {
            seq: le_u16(bytes, 1),
            rtt_ms: le_u16(bytes, 3),
            queue_delay_ms: le_u16(bytes, 5),
            loss_permille: le_u16(bytes, 7),
        })
    }
}

/// Kind byte of one panel report. The tablet sends it before the first
/// telemetry ACK and again whenever rotation or fold state changes.
pub const PANEL_KIND: u8 = 5;

/// Fold-state codes carried by [`ExpressPanel`].
pub mod fold {
    pub const NONE: u8 = 0;
    pub const FOLDED: u8 = 1;
    pub const HALF_OPENED: u8 = 2;
    pub const UNFOLDED: u8 = 3;
    pub const UNKNOWN: u8 = 4;
}

/// One 20-byte panel report. Values are the panel's natural pixel size and
/// rotation, not the already-swapped window size, so the desktop derives the
/// current mode exactly as [`PanelMetrics::mode`] does.
#[repr(C, packed)]
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ExpressPanel {
    pub width: u16,
    pub height: u16,
    pub density_dpi: u16,
    pub rotation: u16,
    pub foldable: u8,
    pub fold_state: u8,
}

impl ExpressPanel {
    pub const WIRE_LEN: usize = EXPRESS_PACKET_LEN;

    pub fn from_metrics(metrics: &PanelMetrics) -> Result<Self> {
        metrics.validate()?;
        let width = u16::try_from(metrics.width_px)
            .map_err(|_| ChoshiError::InvalidPanel("width exceeds 65535".to_owned()))?;
        let height = u16::try_from(metrics.height_px)
            .map_err(|_| ChoshiError::InvalidPanel("height exceeds 65535".to_owned()))?;
        let density_dpi = u16::try_from(metrics.density_dpi)
            .map_err(|_| ChoshiError::InvalidPanel("density exceeds 65535".to_owned()))?;
        let fold_state = if metrics.is_foldable {
            fold_code(metrics.fold_state.as_deref())
        } else {
            fold::NONE
        };
        Ok(Self {
            width,
            height,
            density_dpi,
            rotation: metrics.rotation,
            foldable: u8::from(metrics.is_foldable),
            fold_state,
        })
    }

    pub fn encode(&self) -> [u8; Self::WIRE_LEN] {
        let mut out = [0u8; Self::WIRE_LEN];
        out[0] = PANEL_KIND;
        out[1..3].copy_from_slice(&self.width.to_le_bytes());
        out[3..5].copy_from_slice(&self.height.to_le_bytes());
        out[5..7].copy_from_slice(&self.density_dpi.to_le_bytes());
        out[7..9].copy_from_slice(&self.rotation.to_le_bytes());
        out[9] = self.foldable;
        out[10] = self.fold_state;
        out
    }

    pub fn decode(bytes: &[u8]) -> Result<Self> {
        if bytes.len() != Self::WIRE_LEN || bytes[0] != PANEL_KIND {
            return Err(ChoshiError::InvalidPacket);
        }
        let panel = Self {
            width: le_u16(bytes, 1),
            height: le_u16(bytes, 3),
            density_dpi: le_u16(bytes, 5),
            rotation: le_u16(bytes, 7),
            foldable: bytes[9],
            fold_state: bytes[10],
        };
        if !matches!(panel.rotation, 0 | 90 | 180 | 270)
            || panel.foldable > 1
            || panel.fold_state > fold::UNKNOWN
            || (panel.foldable == 0 && panel.fold_state != fold::NONE)
        {
            return Err(ChoshiError::InvalidPacket);
        }
        Ok(panel)
    }

    pub fn to_metrics(&self) -> Result<PanelMetrics> {
        let fold_state = match self.fold_state {
            fold::NONE => None,
            fold::FOLDED => Some("folded".to_owned()),
            fold::HALF_OPENED => Some("half_opened".to_owned()),
            fold::UNFOLDED => Some("unfolded".to_owned()),
            fold::UNKNOWN => Some("unknown".to_owned()),
            _ => return Err(ChoshiError::InvalidPacket),
        };
        let metrics = PanelMetrics {
            width_px: self.width as u32,
            height_px: self.height as u32,
            density_dpi: self.density_dpi as u32,
            rotation: self.rotation,
            is_foldable: self.foldable != 0,
            fold_state,
        };
        metrics.validate()?;
        Ok(metrics)
    }
}

fn fold_code(state: Option<&str>) -> u8 {
    match state.map(str::to_ascii_lowercase).as_deref() {
        Some("folded") => fold::FOLDED,
        Some("half_opened" | "half-opened") => fold::HALF_OPENED,
        Some("unfolded") => fold::UNFOLDED,
        Some("unknown") | None => fold::UNKNOWN,
        Some(_) => fold::UNKNOWN,
    }
}

/// One frame received on the express lane.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ExpressFrame {
    Input(ExpressInputPacket),
    Telemetry(ExpressTelemetry),
    Panel(ExpressPanel),
}

/// Dispatches a 20-byte express frame by its kind byte.
pub fn decode_express(bytes: &[u8]) -> Result<ExpressFrame> {
    if bytes.len() != EXPRESS_PACKET_LEN {
        return Err(ChoshiError::InvalidPacket);
    }
    match bytes[0] {
        TELEMETRY_KIND => ExpressTelemetry::decode(bytes).map(ExpressFrame::Telemetry),
        PANEL_KIND => ExpressPanel::decode(bytes).map(ExpressFrame::Panel),
        _ => ExpressInputPacket::decode(bytes).map(ExpressFrame::Input),
    }
}

/// Reassembles express frames from the TCP byte stream.
///
/// A socket read carries no frame boundaries, so the reader buffers until
/// [`EXPRESS_PACKET_LEN`] bytes are available and then hands one frame to the
/// callback. A bad frame returns [`ChoshiError::InvalidPacket`]; the record is
/// dropped so the buffer stays bounded, but the caller should normally drop the
/// connection, because the peers disagree on the protocol.
#[derive(Debug, Default)]
pub struct ExpressFrameReader {
    buffer: [u8; EXPRESS_PACKET_LEN],
    filled: usize,
}

impl ExpressFrameReader {
    pub fn push(&mut self, chunk: &[u8], mut on_frame: impl FnMut(ExpressFrame)) -> Result<()> {
        for &byte in chunk {
            self.buffer[self.filled] = byte;
            self.filled += 1;
            if self.filled == EXPRESS_PACKET_LEN {
                self.filled = 0;
                let frame = decode_express(&self.buffer)?;
                on_frame(frame);
            }
        }
        Ok(())
    }

    /// Bytes buffered from the previous read, for diagnostics.
    pub fn pending(&self) -> usize {
        self.filled
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn packet_is_exactly_twenty_bytes() {
        assert_eq!(std::mem::size_of::<ExpressInputPacket>(), 20);
        assert_eq!(
            ExpressInputPacket::pen(1, 2, 3, 4, -5, 6, 7, 8, 9)
                .encode()
                .len(),
            20
        );
    }

    #[test]
    fn pen_packet_round_trips() {
        let packet = ExpressInputPacket::pen(
            3,
            2560,
            1600,
            4096,
            -12,
            34,
            flags::HOVER | flags::CONTACT_BEGIN,
            buttons::BARREL,
            4711,
        );
        let decoded = ExpressInputPacket::decode(&packet.encode()).expect("valid packet");
        assert_eq!(decoded, packet);
        let (x, y, pressure, tilt_x, tilt_y) = (
            decoded.x,
            decoded.y,
            decoded.pressure,
            decoded.tilt_x,
            decoded.tilt_y,
        );
        assert_eq!(x, 2560);
        assert_eq!(y, 1600);
        assert_eq!(pressure, 4096);
        assert_eq!(tilt_x, -12);
        assert_eq!(tilt_y, 34);
    }

    #[test]
    fn rejects_unknown_kind_and_short_buffers() {
        let mut bytes = ExpressInputPacket::mouse(0, 0, 0, 0, 0).encode();
        bytes[0] = 99;
        assert!(ExpressInputPacket::decode(&bytes).is_err());
        assert!(ExpressInputPacket::decode(&bytes[..19]).is_err());
    }

    #[test]
    fn telemetry_frame_round_trips_in_twenty_bytes() {
        let telemetry = ExpressTelemetry {
            seq: 9,
            rtt_ms: 42,
            queue_delay_ms: 7,
            loss_permille: 3,
        };
        let bytes = telemetry.encode();
        assert_eq!(bytes.len(), EXPRESS_PACKET_LEN);
        assert_eq!(bytes[0], TELEMETRY_KIND);
        assert_eq!(
            ExpressTelemetry::decode(&bytes).expect("valid telemetry"),
            telemetry
        );
    }

    #[test]
    fn panel_frame_round_trips_in_twenty_bytes() {
        let metrics = PanelMetrics {
            width_px: 2560,
            height_px: 1600,
            density_dpi: 264,
            rotation: 0,
            is_foldable: true,
            fold_state: Some("folded".to_owned()),
        };
        let panel = ExpressPanel::from_metrics(&metrics).expect("valid metrics");
        let bytes = panel.encode();
        assert_eq!(bytes.len(), EXPRESS_PACKET_LEN);
        assert_eq!(bytes[0], PANEL_KIND);
        let decoded = ExpressPanel::decode(&bytes).expect("valid panel frame");
        assert_eq!(decoded, panel);
        assert_eq!(decoded.to_metrics().expect("metrics"), metrics);
    }

    #[test]
    fn panel_frame_rejects_bad_rotation_and_fold_state() {
        let metrics = PanelMetrics {
            width_px: 2400,
            height_px: 1080,
            density_dpi: 420,
            rotation: 0,
            is_foldable: false,
            fold_state: None,
        };
        let valid = ExpressPanel::from_metrics(&metrics).expect("valid metrics");
        let mut bytes = valid.encode();
        bytes[7..9].copy_from_slice(&45u16.to_le_bytes());
        assert!(ExpressPanel::decode(&bytes).is_err());
        bytes[7..9].copy_from_slice(&0u16.to_le_bytes());
        bytes[9] = 1;
        bytes[10] = fold::HALF_OPENED;
        assert!(ExpressPanel::decode(&bytes).is_ok());
        bytes[9] = 0;
        assert!(
            ExpressPanel::decode(&bytes).is_err(),
            "a non-foldable panel cannot report a fold state"
        );
        let tiny = PanelMetrics {
            width_px: 100,
            height_px: 100,
            ..metrics
        };
        assert!(ExpressPanel::from_metrics(&tiny).is_err());
    }

    #[test]
    fn express_frames_dispatch_by_kind() {
        let input = ExpressInputPacket::key(0x1E, flags::RELEASE, 7);
        assert_eq!(
            decode_express(&input.encode()).expect("input frame"),
            ExpressFrame::Input(input)
        );
        let telemetry = ExpressTelemetry {
            seq: 1,
            rtt_ms: 30,
            queue_delay_ms: 4,
            loss_permille: 0,
        };
        assert_eq!(
            decode_express(&telemetry.encode()).expect("telemetry frame"),
            ExpressFrame::Telemetry(telemetry)
        );
        let panel = PanelMetrics {
            width_px: 2400,
            height_px: 1080,
            density_dpi: 420,
            rotation: 90,
            is_foldable: true,
            fold_state: Some("half_opened".to_owned()),
        };
        let encoded = ExpressPanel::from_metrics(&panel)
            .expect("panel report")
            .encode();
        assert_eq!(
            decode_express(&encoded).expect("panel frame"),
            ExpressFrame::Panel(ExpressPanel::from_metrics(&panel).expect("panel report"))
        );
        assert!(
            ExpressTelemetry::decode(&input.encode()).is_err(),
            "an input frame is not telemetry"
        );
        assert!(decode_express(&[TELEMETRY_KIND; 10]).is_err());
        assert!(decode_express(&[99; EXPRESS_PACKET_LEN]).is_err());
    }

    #[test]
    fn reader_reassembles_split_and_coalesced_frames() {
        let telemetry = ExpressTelemetry {
            seq: 3,
            rtt_ms: 30,
            queue_delay_ms: 4,
            loss_permille: 0,
        };
        let input = ExpressInputPacket::key(0x1E, 0, 9);
        let first = telemetry.encode();
        let second = input.encode();

        let mut reader = ExpressFrameReader::default();
        let mut frames = Vec::new();
        reader
            .push(&first[..7], |frame| frames.push(frame))
            .expect("split prefix");
        assert!(frames.is_empty());
        assert_eq!(reader.pending(), 7);

        let mut rest = first[7..].to_vec();
        rest.extend_from_slice(&second);
        reader
            .push(&rest, |frame| frames.push(frame))
            .expect("completed frames");
        assert_eq!(reader.pending(), 0);
        assert_eq!(
            frames,
            vec![
                ExpressFrame::Telemetry(telemetry),
                ExpressFrame::Input(input)
            ]
        );
    }

    #[test]
    fn reader_drops_a_corrupt_record_and_keeps_its_buffer_bounded() {
        let mut reader = ExpressFrameReader::default();
        let mut seen = 0;
        assert!(reader
            .push(&[99; EXPRESS_PACKET_LEN], |_| seen += 1)
            .is_err());
        assert_eq!(seen, 0);
        assert_eq!(reader.pending(), 0);
        reader
            .push(&ExpressTelemetry::default().encode(), |_| seen += 1)
            .expect("recovers after the dropped record");
        assert_eq!(seen, 1);
    }
}

#[cfg(test)]
mod control_tests {
    use super::*;

    #[test]
    fn control_reader_reassembles_frames_split_across_reads() {
        let first = encode_control(r#"{"sharpness":0.5}"#).expect("first frame");
        let second = encode_control(r#"{"saturation":1.1}"#).expect("second frame");
        let mut reader = ControlReader::new();
        let mut seen: Vec<String> = Vec::new();

        reader
            .push(&first[..3], |body| {
                seen.push(String::from_utf8_lossy(body).into_owned())
            })
            .expect("partial header");

        let mut both = first[3..].to_vec();
        both.extend_from_slice(&second);
        reader
            .push(&both, |body| {
                seen.push(String::from_utf8_lossy(body).into_owned())
            })
            .expect("completed frames");

        assert_eq!(
            seen,
            vec![
                r#"{"sharpness":0.5}"#.to_owned(),
                r#"{"saturation":1.1}"#.to_owned()
            ]
        );
    }

    #[test]
    fn control_reader_rejects_a_payload_over_the_limit() {
        let mut frame = CONTROL_MAGIC.to_vec();
        frame.extend_from_slice(&((CONTROL_MAX_LEN as u16) + 1).to_le_bytes());
        let mut reader = ControlReader::new();
        assert!(reader.push(&frame, |_| {}).is_err());
        assert!(encode_control(&"x".repeat(CONTROL_MAX_LEN + 1)).is_err());
    }
}
