//! Express input lane.
//!
//! Stylus, multi-touch and USB-hub HID traffic travels on a dedicated
//! `TCP_NODELAY` socket so it never queues behind a video keyframe. Every
//! message is exactly [`EXPRESS_PACKET_LEN`] bytes on the wire, in little
//! endian order, so the receiver can parse a packet without a length prefix.
//!
//! The tablet samples its inbound video queue, the path RTT and the drop rate
//! every [`crate::bitrate::ACK_INTERVAL_MS`] ms and returns one telemetry frame
//! over the same `adb` USB transport that carries the video. Telemetry shares
//! the 20-byte record but uses its own kind byte ([`TELEMETRY_KIND`]);
//! [`decode_express`] dispatches input and telemetry onto [`ExpressFrame`].

use crate::{ChoshiError, Result};

/// Wire size of one express input packet.
pub const EXPRESS_PACKET_LEN: usize = 20;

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

/// One frame received on the express lane.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ExpressFrame {
    Input(ExpressInputPacket),
    Telemetry(ExpressTelemetry),
}

/// Dispatches a 20-byte express frame by its kind byte.
pub fn decode_express(bytes: &[u8]) -> Result<ExpressFrame> {
    if bytes.len() != EXPRESS_PACKET_LEN {
        return Err(ChoshiError::InvalidPacket);
    }
    if bytes[0] == TELEMETRY_KIND {
        ExpressTelemetry::decode(bytes).map(ExpressFrame::Telemetry)
    } else {
        ExpressInputPacket::decode(bytes).map(ExpressFrame::Input)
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
            vec![ExpressFrame::Telemetry(telemetry), ExpressFrame::Input(input)]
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
