//! One claim per connected Android device.
//!
//! The engine used to be single-device: one `adb forward` pair, one lane, one
//! virtual display. This module is the registry the rest of the engine can key
//! its state by. A claim owns a display slot and the port pair forwarded to
//! that slot; releasing the claim returns both, so a re-plugged cable reuses
//! the same ports instead of leaking a new pair on every reconnect.

use std::sync::Mutex;

use serde::Serialize;

use crate::panel::PanelMetrics;

/// Display slots per PC. `kMaxVirtualDisplayCount` on the Flutter side is 4.
pub const MAX_DEVICES: usize = 4;

pub const FIRST_VIDEO_PORT: u16 = 7001;
pub const FIRST_INPUT_PORT: u16 = 7002;

/// One device's slice of the engine.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct DeviceClaim {
    pub serial: String,
    /// 0-based display slot, stable while the device stays connected.
    pub slot: usize,
    pub video_port: u16,
    pub input_port: u16,
    /// Last panel metrics this device reported on the express lane.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub panel: Option<PanelMetrics>,
}

impl DeviceClaim {
    pub fn display_instance(&self) -> usize {
        self.slot + 1
    }
}

#[derive(Debug, Default)]
pub struct SessionRegistry {
    claims: Vec<DeviceClaim>,
}

impl SessionRegistry {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn claims(&self) -> &[DeviceClaim] {
        &self.claims
    }

    pub fn get(&self, serial: &str) -> Option<&DeviceClaim> {
        self.claims.iter().find(|claim| claim.serial == serial)
    }

    fn free_slot(&self) -> Option<usize> {
        (0..MAX_DEVICES).find(|slot| !self.claims.iter().any(|claim| claim.slot == *slot))
    }

    /// Claims the lowest free slot for `serial`. Claiming a device that is
    /// already claimed returns its existing claim, so a repeated link start
    /// does not allocate a second port pair.
    pub fn claim(&mut self, serial: &str) -> Option<DeviceClaim> {
        if let Some(existing) = self.get(serial) {
            return Some(existing.clone());
        }
        if serial.is_empty() {
            return None;
        }
        let slot = self.free_slot()?;
        let claim = DeviceClaim {
            serial: serial.to_owned(),
            slot,
            video_port: FIRST_VIDEO_PORT + 2 * slot as u16,
            input_port: FIRST_INPUT_PORT + 2 * slot as u16,
            panel: None,
        };
        self.claims.push(claim.clone());
        Some(claim)
    }

    /// Records the panel metrics the device reported. Returns the updated
    /// claim, or `None` when the device is not currently claimed.
    pub fn set_panel(&mut self, serial: &str, panel: PanelMetrics) -> Option<DeviceClaim> {
        let claim = self
            .claims
            .iter_mut()
            .find(|claim| claim.serial == serial)?;
        claim.panel = Some(panel);
        Some(claim.clone())
    }

    /// Drops the claim for `serial`, freeing its slot and ports. Returns the
    /// claim that was released, or `None` when the device was not claimed.
    pub fn release(&mut self, serial: &str) -> Option<DeviceClaim> {
        let index = self
            .claims
            .iter()
            .position(|claim| claim.serial == serial)?;
        Some(self.claims.remove(index))
    }

    pub fn clear(&mut self) {
        self.claims.clear();
    }

    pub fn is_full(&self) -> bool {
        self.claims.len() >= MAX_DEVICES
    }
}

static SESSIONS: Mutex<Option<SessionRegistry>> = Mutex::new(None);

fn with_registry<T>(f: impl FnOnce(&mut SessionRegistry) -> T) -> T {
    let mut guard = SESSIONS
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    f(guard.get_or_insert_with(SessionRegistry::new))
}

pub fn claim(serial: &str) -> Option<DeviceClaim> {
    with_registry(|registry| registry.claim(serial))
}

pub fn release(serial: &str) -> Option<DeviceClaim> {
    with_registry(|registry| registry.release(serial))
}

pub fn get(serial: &str) -> Option<DeviceClaim> {
    with_registry(|registry| registry.get(serial).cloned())
}

pub fn claims() -> Vec<DeviceClaim> {
    with_registry(|registry| registry.claims().to_vec())
}

pub fn set_panel(serial: &str, panel: PanelMetrics) -> Option<DeviceClaim> {
    with_registry(|registry| registry.set_panel(serial, panel))
}

pub fn clear() {
    with_registry(SessionRegistry::clear)
}

pub fn claim_json(serial: &str) -> String {
    match claim(serial) {
        Some(claim) => serde_json::json!({
            "ok": true,
            "claim": claim,
            "device_count": claims().len(),
        }),
        None => serde_json::json!({
            "ok": false,
            "error": if claims().len() >= MAX_DEVICES {
                "all display slots are in use"
            } else {
                "a device serial is required"
            },
            "device_count": claims().len(),
        }),
    }
    .to_string()
}

pub fn release_json(serial: &str) -> String {
    let released = release(serial);
    serde_json::json!({
        "ok": released.is_some(),
        "released": released,
        "device_count": claims().len(),
    })
    .to_string()
}

pub fn devices_json() -> String {
    serde_json::json!({
        "max_devices": MAX_DEVICES,
        "devices": claims(),
    })
    .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn registry() -> SessionRegistry {
        SessionRegistry::new()
    }

    #[test]
    fn two_devices_get_distinct_port_pairs() {
        let mut registry = registry();
        let phone = registry.claim("R58M1234").unwrap();
        let tablet = registry.claim("R58M5678").unwrap();
        assert_eq!(phone.slot, 0);
        assert_eq!(tablet.slot, 1);
        assert_eq!((phone.video_port, phone.input_port), (7001, 7002));
        assert_eq!((tablet.video_port, tablet.input_port), (7003, 7004));
    }

    #[test]
    fn reconnecting_the_same_device_keeps_its_claim() {
        let mut registry = registry();
        let first = registry.claim("R58M1234").unwrap();
        let second = registry.claim("R58M1234").unwrap();
        assert_eq!(first, second);
        assert_eq!(registry.claims().len(), 1);
    }

    #[test]
    fn releasing_frees_the_slot_for_the_next_device() {
        let mut registry = registry();
        registry.claim("R58M1234").unwrap();
        let tablet = registry.claim("R58M5678").unwrap();
        let released = registry.release("R58M1234").unwrap();
        assert_eq!(released.slot, 0);
        let replacement = registry.claim("R58M9999").unwrap();
        assert_eq!(replacement.slot, 0);
        assert_eq!(replacement.video_port, 7001);
        assert_eq!(registry.get("R58M5678").unwrap().slot, tablet.slot);
        assert!(registry.release("R58M1234").is_none());
    }

    #[test]
    fn fifth_device_is_refused_and_unknown_release_is_reported() {
        let mut registry = registry();
        for index in 0..MAX_DEVICES {
            assert!(registry.claim(&format!("serial-{index}")).is_some());
        }
        assert!(registry.is_full());
        assert!(registry.claim("serial-9").is_none());
        assert!(registry.release("serial-9").is_none());
        registry.release("serial-0").unwrap();
        assert!(registry.claim("serial-9").is_some());
    }

    #[test]
    fn empty_serial_is_never_claimed() {
        let mut registry = registry();
        assert!(registry.claim("").is_none());
        assert!(registry.claims().is_empty());
    }

    #[test]
    fn claim_reports_the_display_instance_one_based() {
        let mut registry = registry();
        assert_eq!(registry.claim("a").unwrap().display_instance(), 1);
        assert_eq!(registry.claim("b").unwrap().display_instance(), 2);
    }

    #[test]
    fn panel_metrics_stay_with_the_claim_that_reported_them() {
        let mut registry = registry();
        registry.claim("R58M1234").unwrap();
        registry.claim("R58M5678").unwrap();
        let panel = PanelMetrics {
            width_px: 2400,
            height_px: 1080,
            density_dpi: 400,
            rotation: 90,
            is_foldable: false,
            fold_state: None,
        };
        let updated = registry.set_panel("R58M5678", panel.clone()).unwrap();
        assert_eq!(updated.slot, 1);
        assert_eq!(updated.panel, Some(panel));
        assert_eq!(registry.get("R58M1234").unwrap().panel, None);
        assert!(registry
            .set_panel("missing", updated.panel.unwrap())
            .is_none());
    }

    #[test]
    fn reconnecting_after_release_drops_the_old_panel() {
        let mut registry = registry();
        let panel = PanelMetrics {
            width_px: 1920,
            height_px: 1200,
            density_dpi: 264,
            rotation: 0,
            is_foldable: false,
            fold_state: None,
        };
        registry.claim("R58M1234").unwrap();
        registry.set_panel("R58M1234", panel).unwrap();
        registry.release("R58M1234").unwrap();
        assert_eq!(registry.claim("R58M1234").unwrap().panel, None);
    }
}
