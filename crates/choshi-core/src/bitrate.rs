//! Adaptive encoder bitrate for the wired link.
//!
//! The tablet samples its inbound socket queue, the path RTT and the drop rate
//! every [`ACK_INTERVAL_MS`] milliseconds and returns one telemetry ACK over the
//! express lane. [`BitrateController`] turns those samples into the next target
//! for the encoder.
//!
//! The USB link is the hard ceiling, not a suggestion: [`BitrateLimits::for_link`]
//! reads it from [`UsbLinkSpeed::recommended_bitrate_kbps`], so a USB 2.0 cable
//! can never be pushed past the rate the hub negotiated. Within that ceiling the
//! controller is AIMD with hysteresis: congestion (loss, queue growth or a high
//! RTT) cuts by 12.5% at once, and the target only climbs after half a second of
//! clean ACKs.

use crate::{input_lane::ExpressTelemetry, usb_inspector::UsbLinkSpeed};

/// Cadence of the tablet's telemetry ACK.
pub const ACK_INTERVAL_MS: u32 = 50;

/// Fraction of the ceiling the stream starts at when a session opens.
const START_PERCENT: u32 = 60;
/// One increase step is this fraction of the ceiling, per ACK.
const INCREASE_DIVISOR: u32 = 100;
/// Congestion cuts the target by 1 - 7/8 = 12.5%.
const DECREASE_NUMERATOR: u32 = 7;
const DECREASE_DENOMINATOR: u32 = 8;
/// Clean ACKs required before the target may climb again (500 ms).
const HEALTHY_ACKS_BEFORE_RAISE: u8 = 10;

/// Above this drop rate the link is treated as congested (2%).
const LOSS_CONGESTED_PERMILLE: u16 = 20;
/// Below this drop rate a sample counts as healthy (0.5%).
const LOSS_HEALTHY_PERMILLE: u16 = 5;
/// Queue growth above this is congestion.
const QUEUE_CONGESTED_MS: u32 = 60;
/// Queue growth at or below this is healthy.
const QUEUE_HEALTHY_MS: u32 = 20;
/// Path RTT above this is congestion.
const RTT_CONGESTED_MS: u32 = 150;
/// Path RTT at or below this is healthy.
const RTT_HEALTHY_MS: u32 = 80;

/// The range the controller may pick from.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BitrateLimits {
    /// Hard ceiling: the negotiated USB link's recommendation.
    pub ceiling_kbps: u32,
    /// Never starve the stream below this, even on a bad sample.
    pub floor_kbps: u32,
}

impl BitrateLimits {
    /// Limits for an explicit ceiling. The floor is a tenth of the ceiling,
    /// clamped to 500 kbps, and never above the ceiling itself.
    pub fn with_ceiling(ceiling_kbps: u32) -> Self {
        let ceiling_kbps = ceiling_kbps.max(1);
        let floor_kbps = (ceiling_kbps / 10).max(500).min(ceiling_kbps);
        Self {
            ceiling_kbps,
            floor_kbps,
        }
    }

    /// Limits derived from the negotiated USB link speed.
    pub fn for_link(speed: UsbLinkSpeed) -> Self {
        Self::with_ceiling(speed.recommended_bitrate_kbps())
    }
}

/// One 50 ms sample from the tablet.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct LinkTelemetry {
    /// Path round-trip time, baseline included.
    pub rtt_ms: u32,
    /// Extra delay the receiver's socket queue adds on top of the path.
    pub queue_delay_ms: u32,
    /// Frames dropped since the previous ACK, in permille.
    pub loss_permille: u16,
}

impl From<ExpressTelemetry> for LinkTelemetry {
    fn from(frame: ExpressTelemetry) -> Self {
        Self {
            rtt_ms: frame.rtt_ms as u32,
            queue_delay_ms: frame.queue_delay_ms as u32,
            loss_permille: frame.loss_permille,
        }
    }
}

/// AIMD controller for the video encoder target.
#[derive(Clone, Debug)]
pub struct BitrateController {
    limits: BitrateLimits,
    target_kbps: u32,
    healthy_acks: u8,
}

impl BitrateController {
    /// Starts at 60% of the link's recommendation.
    pub fn for_link(speed: UsbLinkSpeed) -> Self {
        Self::with_limits(BitrateLimits::for_link(speed))
    }

    pub fn with_limits(limits: BitrateLimits) -> Self {
        let target_kbps = (limits.ceiling_kbps * START_PERCENT / 100)
            .clamp(limits.floor_kbps, limits.ceiling_kbps);
        Self {
            limits,
            target_kbps,
            healthy_acks: 0,
        }
    }

    pub fn target_kbps(&self) -> u32 {
        self.target_kbps
    }

    pub fn limits(&self) -> BitrateLimits {
        self.limits
    }

    /// Applies new limits, for example after the tablet re-negotiated its USB
    /// speed. The target is clamped into the new range; the healthy streak
    /// restarts so a wider link does not jump to its ceiling immediately.
    pub fn set_limits(&mut self, limits: BitrateLimits) {
        self.limits = limits;
        self.target_kbps = self
            .target_kbps
            .clamp(limits.floor_kbps, limits.ceiling_kbps);
        self.healthy_acks = 0;
    }

    /// Consumes one telemetry ACK and returns the next target.
    pub fn on_telemetry(&mut self, ack: LinkTelemetry) -> u32 {
        let congested = ack.loss_permille >= LOSS_CONGESTED_PERMILLE
            || ack.queue_delay_ms >= QUEUE_CONGESTED_MS
            || ack.rtt_ms >= RTT_CONGESTED_MS;
        let healthy = ack.loss_permille <= LOSS_HEALTHY_PERMILLE
            && ack.queue_delay_ms <= QUEUE_HEALTHY_MS
            && ack.rtt_ms <= RTT_HEALTHY_MS;
        if congested {
            self.target_kbps = self.decreased();
            self.healthy_acks = 0;
        } else if healthy {
            self.healthy_acks = self.healthy_acks.saturating_add(1);
            if self.healthy_acks >= HEALTHY_ACKS_BEFORE_RAISE {
                self.target_kbps = self.increased();
            }
        } else {
            // Elevated but unconfirmed: hold the target, restart the streak.
            self.healthy_acks = 0;
        }
        self.target_kbps
    }

    fn decreased(&self) -> u32 {
        let cut = self.target_kbps * DECREASE_NUMERATOR / DECREASE_DENOMINATOR;
        cut.max(self.limits.floor_kbps).min(self.target_kbps)
    }

    fn increased(&self) -> u32 {
        let step = (self.limits.ceiling_kbps / INCREASE_DIVISOR).max(1);
        (self.target_kbps + step).min(self.limits.ceiling_kbps)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn healthy() -> LinkTelemetry {
        LinkTelemetry {
            rtt_ms: 30,
            queue_delay_ms: 5,
            loss_permille: 0,
        }
    }

    fn congested() -> LinkTelemetry {
        LinkTelemetry {
            rtt_ms: 240,
            queue_delay_ms: 120,
            loss_permille: 40,
        }
    }

    #[test]
    fn starts_at_sixty_percent_and_ramps_to_the_usb_ceiling() {
        let mut controller = BitrateController::for_link(UsbLinkSpeed::High);
        assert_eq!(controller.target_kbps(), 13_200);
        for _ in 0..400 {
            controller.on_telemetry(healthy());
            assert!(controller.target_kbps() <= 22_000);
        }
        assert_eq!(controller.target_kbps(), 22_000);
    }

    #[test]
    fn congestion_cuts_once_per_ack_and_never_goes_below_the_floor() {
        let mut controller = BitrateController::for_link(UsbLinkSpeed::High);
        let first = controller.on_telemetry(congested());
        assert!(first < 13_200, "congestion must cut the target: {first}");
        for _ in 0..400 {
            controller.on_telemetry(congested());
        }
        assert_eq!(controller.target_kbps(), controller.limits().floor_kbps);
        assert!(controller.target_kbps() >= 500);
    }

    #[test]
    fn unconfirmed_pressure_holds_the_target_and_breaks_the_streak() {
        let mut controller = BitrateController::for_link(UsbLinkSpeed::High);
        let elevated = LinkTelemetry {
            rtt_ms: 120,
            queue_delay_ms: 30,
            loss_permille: 10,
        };
        for _ in 0..9 {
            controller.on_telemetry(healthy());
        }
        assert_eq!(controller.target_kbps(), 13_200);
        controller.on_telemetry(elevated);
        for _ in 0..9 {
            controller.on_telemetry(healthy());
        }
        assert_eq!(
            controller.target_kbps(),
            13_200,
            "the elevated sample restarts the healthy streak"
        );
        controller.on_telemetry(healthy());
        assert_eq!(controller.target_kbps(), 13_420);
    }

    #[test]
    fn a_slower_link_clamps_the_target_immediately() {
        let mut controller = BitrateController::for_link(UsbLinkSpeed::SuperSpeed);
        for _ in 0..400 {
            controller.on_telemetry(healthy());
        }
        assert_eq!(controller.target_kbps(), 55_000);
        controller.set_limits(BitrateLimits::for_link(UsbLinkSpeed::High));
        assert_eq!(controller.target_kbps(), 22_000);
    }

    #[test]
    fn weak_links_still_have_a_usable_range() {
        for speed in [
            UsbLinkSpeed::Low,
            UsbLinkSpeed::Full,
            UsbLinkSpeed::High,
            UsbLinkSpeed::Unknown,
        ] {
            let limits = BitrateLimits::for_link(speed);
            assert!(limits.floor_kbps >= 500);
            assert!(limits.floor_kbps <= limits.ceiling_kbps);
            let controller = BitrateController::for_link(speed);
            assert!(controller.target_kbps() >= limits.floor_kbps);
            assert!(controller.target_kbps() <= limits.ceiling_kbps);
        }
    }

    #[test]
    fn a_wire_frame_drives_the_controller() {
        use crate::input_lane::{decode_express, ExpressFrame, ExpressTelemetry};

        let frame = ExpressTelemetry {
            seq: 12,
            rtt_ms: 240,
            queue_delay_ms: 120,
            loss_permille: 40,
        };
        let decoded = decode_express(&frame.encode()).expect("telemetry frame");
        let ExpressFrame::Telemetry(telemetry) = decoded else {
            panic!("a telemetry frame must not decode as input");
        };
        let mut controller = BitrateController::for_link(UsbLinkSpeed::High);
        let target = controller.on_telemetry(telemetry.into());
        assert!(
            target < 13_200,
            "congested ACK must cut the target: {target}"
        );
        assert_eq!(target, 11_550);
    }
}
