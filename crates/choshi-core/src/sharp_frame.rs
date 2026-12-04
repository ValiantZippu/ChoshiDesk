//! Idle sharp-frame trigger for the wired second screen.
//!
//! While a pen or mouse is moving, the encoder spends its budget on motion and
//! fine text or line art can soften. Once input stops, one fresh refinement
//! pass replaces the last motion frame with a clean one, so a drawing snaps
//! back to full sharpness between strokes.
//!
//! [`SharpFrameGate`] is a pure clock: it is fed every express input record and
//! reports one request per idle period. It never fires twice for the same
//! pause, and a new input record re-arms it.

use std::time::{Duration, Instant};

/// How long input must be silent before the refinement pass is requested.
pub const IDLE_AFTER: Duration = Duration::from_millis(80);

#[derive(Debug, Default)]
pub struct SharpFrameGate {
    last_input: Option<Instant>,
    requested: bool,
}

impl SharpFrameGate {
    pub const fn new() -> Self {
        Self {
            last_input: None,
            requested: false,
        }
    }

    /// Records one pointer or key record and re-arms the gate.
    pub fn note_input(&mut self, now: Instant) {
        self.last_input = Some(now);
        self.requested = false;
    }

    /// Returns `true` once, after [`IDLE_AFTER`] has passed without input.
    pub fn poll(&mut self, now: Instant) -> bool {
        if self.requested {
            return false;
        }
        let Some(last_input) = self.last_input else {
            return false;
        };
        if now.saturating_duration_since(last_input) < IDLE_AFTER {
            return false;
        }
        self.requested = true;
        true
    }

    /// Clears the last input so a stopped lane cannot fire a stale request.
    pub fn reset(&mut self) {
        *self = Self::new();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_pause_requests_exactly_one_refinement() {
        let start = Instant::now();
        let mut gate = SharpFrameGate::new();
        assert!(!gate.poll(start), "no input has been seen yet");

        gate.note_input(start);
        assert!(!gate.poll(start + Duration::from_millis(79)));
        assert!(gate.poll(start + IDLE_AFTER));
        assert!(
            !gate.poll(start + Duration::from_secs(5)),
            "a stale pause must not keep asking for frames"
        );
    }

    #[test]
    fn new_input_rearms_the_gate() {
        let start = Instant::now();
        let mut gate = SharpFrameGate::new();
        gate.note_input(start);
        assert!(gate.poll(start + IDLE_AFTER));

        let resumed = start + Duration::from_secs(1);
        gate.note_input(resumed);
        assert!(!gate.poll(resumed + Duration::from_millis(40)));
        assert!(gate.poll(resumed + IDLE_AFTER));
    }

    #[test]
    fn reset_drops_the_pending_pause() {
        let start = Instant::now();
        let mut gate = SharpFrameGate::new();
        gate.note_input(start);
        gate.reset();
        assert!(!gate.poll(start + Duration::from_secs(1)));
    }
}
