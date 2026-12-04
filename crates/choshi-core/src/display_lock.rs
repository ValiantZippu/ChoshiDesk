//! Hardware-ID monitor lock for the wired second screen.
//!
//! A numeric monitor index is not stable: plugging in an HDMI or USB-C display
//! reorders the list and the tablet stream jumps to the wrong panel. This
//! module identifies the target by its PnP hardware ID (`CHOSHI_VDD_01` in the
//! virtual-display EDID) and only falls back to a panel-size match when the
//! preferred ID is absent.
//!
//! The resolution helpers drive `ChangeDisplaySettingsExW` with the tablet's
//! 16:10 presets, so the panel can be switched without a stream restart.

use serde::Serialize;

/// Hardware ID embedded in the Choshi virtual display's EDID.
pub const CHOSHI_VDD_ID: &str = "CHOSHI_VDD_01";

/// Native panel size of the target tablet (Galaxy Tab S5e).
pub const PANEL_WIDTH: u32 = 2560;
pub const PANEL_HEIGHT: u32 = 1600;

/// One selectable 16:10 mode.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct ResolutionPreset {
    pub width: u32,
    pub height: u32,
    pub refresh_hz: u32,
    pub label: &'static str,
}

pub const PRESETS: [ResolutionPreset; 3] = [
    ResolutionPreset {
        width: 2560,
        height: 1600,
        refresh_hz: 60,
        label: "2560x1600",
    },
    ResolutionPreset {
        width: 1920,
        height: 1200,
        refresh_hz: 60,
        label: "1920x1200",
    },
    ResolutionPreset {
        width: 1280,
        height: 800,
        refresh_hz: 60,
        label: "1280x800",
    },
];

/// A monitor as the lock sees it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct MonitorInfo {
    /// Windows device name, e.g. `\\.\DISPLAY2`.
    pub device_name: String,
    /// Human-readable adapter/monitor string.
    pub device_string: String,
    /// PnP hardware ID (`DISPLAY_DEVICEW.DeviceID`), empty when unavailable.
    pub hardware_id: String,
    pub width: u32,
    pub height: u32,
    pub refresh_hz: u32,
    pub primary: bool,
}

impl MonitorInfo {
    /// True when the monitor carries the requested hardware ID. Matching is
    /// case-insensitive and accepts either the bare token (`CHOSHI_VDD_01`) or
    /// a PnP string that contains it (`MONITOR\CHOSHI_VDD_01\{...}`).
    pub fn matches_hardware_id(&self, wanted: &str) -> bool {
        matches_hardware_id(&self.hardware_id, wanted)
    }

    /// True when this monitor is the tablet panel at its native size.
    pub fn is_panel(&self) -> bool {
        self.width == PANEL_WIDTH && self.height == PANEL_HEIGHT
    }
}

/// Case-insensitive containment check used by [`MonitorInfo::matches_hardware_id`].
pub fn matches_hardware_id(hardware_id: &str, wanted: &str) -> bool {
    let wanted = wanted.trim();
    !wanted.is_empty() && hardware_id.to_ascii_lowercase().contains(&wanted.to_ascii_lowercase())
}

/// Picks the monitor to stream. The preferred hardware ID wins; otherwise the
/// first monitor at the tablet's native 2560×1600 size is used. Returns `None`
/// rather than guessing when neither is present.
pub fn choose_target(monitors: &[MonitorInfo], preferred: Option<&str>) -> Option<MonitorInfo> {
    if let Some(preferred) = preferred {
        if let Some(found) = monitors.iter().find(|m| m.matches_hardware_id(preferred)) {
            return Some(found.clone());
        }
    }
    monitors.iter().find(|m| m.is_panel()).cloned()
}

/// Keeps each published display index bound to the physical monitor it first
/// advertised, so plugging in an HDMI or USB-C display appends instead of
/// shifting the tablet's index out from under a live stream.
///
/// The anchor is the PnP hardware ID when the live monitor list provides one,
/// and the Windows device name (`\\.\DISPLAY2`) otherwise. Capture and the
/// published list therefore both keep following the same panel even when
/// Windows renumbers its device names. The virtual display takes slot 0 as
/// soon as it is enumerated, because that is the slot the wired link streams.
/// Anchoring is inert until the wired link enables it.
#[derive(Debug, Default)]
pub struct DisplayAnchors {
    enabled: bool,
    keys: Vec<Option<String>>,
}

impl DisplayAnchors {
    pub const fn new() -> Self {
        Self {
            enabled: false,
            keys: Vec::new(),
        }
    }

    /// Clearing the anchors on disable means the next enable adopts the
    /// current layout instead of resurrecting a stale one.
    pub fn set_enabled(&mut self, enabled: bool) {
        if self.enabled != enabled {
            self.keys.clear();
        }
        self.enabled = enabled;
    }

    /// Applies the anchors to one requested index.
    pub fn index(&mut self, keys: &[String], index: usize) -> usize {
        self.order(keys).get(index).copied().unwrap_or(index)
    }

    /// Returns a permutation of `keys` positions. Anchored monitors keep their
    /// relative published order and compact into the lowest free slot when an
    /// earlier monitor disappears; unanchored displays are appended in their
    /// enumeration order. The virtual display is inserted at slot 0 the first
    /// time it appears, including when it is attached after the link started.
    pub fn order(&mut self, keys: &[String]) -> Vec<usize> {
        let slots = keys.len();
        if !self.enabled {
            self.keys.clear();
            return (0..slots).collect();
        }
        self.anchor_preferred_first(keys);

        let mut order: Vec<Option<usize>> = vec![None; slots];
        let mut used = vec![false; slots];
        let mut slot = 0;
        for anchor in &self.keys {
            let Some(anchor) = anchor else {
                continue;
            };
            let Some(position) = keys.iter().position(|key| key == anchor) else {
                continue;
            };
            if used[position] {
                continue;
            }
            if slot == slots {
                break;
            }
            order[slot] = Some(position);
            used[position] = true;
            slot += 1;
        }

        let mut next = 0;
        for cell in order.iter_mut() {
            if cell.is_some() {
                continue;
            }
            while next < slots && used[next] {
                next += 1;
            }
            if next < slots {
                *cell = Some(next);
                used[next] = true;
            }
        }

        let order: Vec<usize> = order.into_iter().flatten().collect();
        self.keys = order
            .iter()
            .map(|&position| Some(keys[position].clone()))
            .collect();
        order
    }

    /// Seeds the virtual display ahead of any anchors collected before it was
    /// attached. Once anchored it keeps its slot, so this moves at most once.
    fn anchor_preferred_first(&mut self, keys: &[String]) {
        if self
            .keys
            .iter()
            .flatten()
            .any(|key| matches_hardware_id(key, CHOSHI_VDD_ID))
        {
            return;
        }
        let Some(position) = keys
            .iter()
            .position(|key| matches_hardware_id(key, CHOSHI_VDD_ID))
        else {
            return;
        };
        self.keys.insert(0, Some(keys[position].clone()));
    }
}

/// Maps the capture device names to the identities the anchors track. A
/// hardware ID survives a Windows device renumber; the device name is only a
/// fallback for a monitor whose EDID cannot be read.
#[cfg(any(target_os = "windows", test))]
fn identities_from(names: &[String], monitors: &[MonitorInfo]) -> Vec<String> {
    names
        .iter()
        .map(|name| {
            monitors
                .iter()
                .find(|monitor| monitor.device_name.eq_ignore_ascii_case(name))
                .filter(|monitor| !monitor.hardware_id.trim().is_empty())
                .map(|monitor| monitor.hardware_id.clone())
                .unwrap_or_else(|| name.clone())
        })
        .collect()
}

fn display_identities(names: &[String]) -> Vec<String> {
    #[cfg(target_os = "windows")]
    {
        identities_from(names, &enumerate())
    }
    #[cfg(not(target_os = "windows"))]
    {
        names.to_vec()
    }
}

static DISPLAY_ANCHORS: std::sync::Mutex<DisplayAnchors> =
    std::sync::Mutex::new(DisplayAnchors::new());

fn anchors() -> std::sync::MutexGuard<'static, DisplayAnchors> {
    DISPLAY_ANCHORS
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// Enables or disables index anchoring for the whole process. The wired link
/// enables it before its session starts and disables it on teardown.
pub fn set_display_anchoring(enabled: bool) {
    anchors().set_enabled(enabled);
}

/// Applies the current anchors to a display-name snapshot. Names are resolved
/// to PnP hardware IDs before matching, so a renumber does not move a panel.
pub fn anchor_order(names: &[String]) -> Vec<usize> {
    let mut manager = anchors();
    if !manager.enabled {
        return manager.order(names);
    }
    drop(manager);
    let keys = display_identities(names);
    anchors().order(&keys)
}

/// Maps one requested capture index onto the physical display it names.
pub fn anchored_index(names: &[String], index: usize) -> usize {
    let mut manager = anchors();
    if !manager.enabled {
        return manager.index(names, index);
    }
    drop(manager);
    let keys = display_identities(names);
    anchors().index(&keys, index)
}

/// Resolves a preset by its display label (`2560x1600`, ...).
pub fn preset_by_label(label: &str) -> Option<ResolutionPreset> {
    PRESETS.iter().copied().find(|p| p.label == label)
}

/// Resolves a preset by exact mode, or the nearest 16:10 preset at or below
/// the requested size so an unsupported mode still lands on the panel.
pub fn preset_for_size(width: u32, height: u32) -> ResolutionPreset {
    if let Some(exact) = PRESETS
        .iter()
        .copied()
        .find(|p| p.width == width && p.height == height)
    {
        return exact;
    }
    PRESETS
        .iter()
        .copied()
        .filter(|p| p.width <= width && p.height <= height)
        .max_by_key(|p| p.width)
        .unwrap_or(PRESETS[PRESETS.len() - 1])
}

pub fn is_supported() -> bool {
    cfg!(target_os = "windows")
}

/// Live monitor list, empty on non-Windows hosts.
pub fn enumerate() -> Vec<MonitorInfo> {
    imp::enumerate()
}

/// Locks onto the preferred hardware ID, else the native panel size.
pub fn lock_target(preferred: Option<&str>) -> Option<MonitorInfo> {
    choose_target(&enumerate(), preferred.or(Some(CHOSHI_VDD_ID)))
}

/// Applies an exact mode to a monitor device. On success the new mode is
/// persisted in the registry, matching the upstream resolution switcher.
pub fn set_resolution(
    device_name: &str,
    width: u32,
    height: u32,
    refresh_hz: u32,
) -> crate::Result<()> {
    if device_name.trim().is_empty() || width == 0 || height == 0 {
        return Err(crate::ChoshiError::Win32(
            "invalid display mode request".to_owned(),
        ));
    }
    imp::set_resolution(device_name, width, height, refresh_hz)
}

/// Applies one of the tablet presets to a monitor device.
pub fn set_preset(device_name: &str, preset: ResolutionPreset) -> crate::Result<()> {
    set_resolution(device_name, preset.width, preset.height, preset.refresh_hz)
}

/// JSON snapshot for the desktop link card.
pub fn monitors_json() -> String {
    let monitors = enumerate();
    let target = choose_target(&monitors, Some(CHOSHI_VDD_ID));
    serde_json::json!({
        "supported": is_supported(),
        "preferred_id": CHOSHI_VDD_ID,
        "panel": {"width": PANEL_WIDTH, "height": PANEL_HEIGHT},
        "monitors": monitors,
        "target": target,
        "presets": PRESETS,
    })
    .to_string()
}

#[cfg(target_os = "windows")]
mod imp {
    use super::{MonitorInfo, CHOSHI_VDD_ID, PANEL_HEIGHT, PANEL_WIDTH};
    use crate::{ChoshiError, Result};
    use windows::core::PCWSTR;
    use windows::Win32::Graphics::Gdi::{
        ChangeDisplaySettingsExW, EnumDisplayDevicesW, EnumDisplaySettingsExW, CDS_GLOBAL,
        CDS_RESET, CDS_UPDATEREGISTRY, DEVMODEW, DISPLAY_DEVICEW, DISPLAY_DEVICE_ACTIVE,
        DISPLAY_DEVICE_MIRRORING_DRIVER, DISPLAY_DEVICE_PRIMARY_DEVICE, DISP_CHANGE_SUCCESSFUL,
        DM_DISPLAYFREQUENCY, DM_PELSHEIGHT, DM_PELSWIDTH, ENUM_CURRENT_SETTINGS,
    };

    fn utf16_field(value: &[u16]) -> String {
        let len = value.iter().position(|&c| c == 0).unwrap_or(value.len());
        String::from_utf16_lossy(&value[..len])
    }

    fn active(device: &DISPLAY_DEVICEW) -> bool {
        (device.StateFlags & DISPLAY_DEVICE_ACTIVE) != Default::default()
            && (device.StateFlags & DISPLAY_DEVICE_MIRRORING_DRIVER) == Default::default()
    }

    fn monitor_of(adapter_name: &[u16]) -> (String, String) {
        let mut monitor = DISPLAY_DEVICEW {
            cb: std::mem::size_of::<DISPLAY_DEVICEW>() as u32,
            ..Default::default()
        };
        let ok = unsafe {
            EnumDisplayDevicesW(PCWSTR(adapter_name.as_ptr()), 0, &mut monitor, 0)
        };
        if ok.as_bool() {
            (
                utf16_field(&monitor.DeviceID),
                utf16_field(&monitor.DeviceString),
            )
        } else {
            (String::new(), String::new())
        }
    }

    pub fn enumerate() -> Vec<MonitorInfo> {
        let mut monitors = Vec::new();
        let mut index = 0u32;
        loop {
            let mut adapter = DISPLAY_DEVICEW {
                cb: std::mem::size_of::<DISPLAY_DEVICEW>() as u32,
                ..Default::default()
            };
            let ok = unsafe { EnumDisplayDevicesW(PCWSTR::null(), index, &mut adapter, 0) };
            if !ok.as_bool() {
                break;
            }
            index += 1;
            if !active(&adapter) {
                continue;
            }

            let mut mode = DEVMODEW {
                dmSize: std::mem::size_of::<DEVMODEW>() as u16,
                ..Default::default()
            };
            let ok = unsafe {
                EnumDisplaySettingsExW(
                    PCWSTR(adapter.DeviceName.as_ptr()),
                    ENUM_CURRENT_SETTINGS,
                    &mut mode,
                    Default::default(),
                )
            };
            if !ok.as_bool() || mode.dmPelsWidth == 0 || mode.dmPelsHeight == 0 {
                continue;
            }

            let (hardware_id, monitor_string) = monitor_of(&adapter.DeviceName);
            let device_string = if monitor_string.is_empty() {
                utf16_field(&adapter.DeviceString)
            } else {
                monitor_string
            };
            monitors.push(MonitorInfo {
                device_name: utf16_field(&adapter.DeviceName),
                device_string,
                hardware_id,
                width: mode.dmPelsWidth,
                height: mode.dmPelsHeight,
                refresh_hz: mode.dmDisplayFrequency,
                primary: (adapter.StateFlags & DISPLAY_DEVICE_PRIMARY_DEVICE)
                    != Default::default(),
            });
        }
        // A panel whose EDID is unreadable still has its native geometry.
        for monitor in &mut monitors {
            if monitor.hardware_id.is_empty()
                && monitor.width == PANEL_WIDTH
                && monitor.height == PANEL_HEIGHT
            {
                monitor.hardware_id = CHOSHI_VDD_ID.to_owned();
            }
        }
        monitors
    }

    pub fn set_resolution(device_name: &str, width: u32, height: u32, refresh_hz: u32) -> Result<()> {
        let wide: Vec<u16> = device_name.encode_utf16().chain(std::iter::once(0)).collect();
        let mut mode = DEVMODEW {
            dmSize: std::mem::size_of::<DEVMODEW>() as u16,
            ..Default::default()
        };
        unsafe {
            let ok = EnumDisplaySettingsExW(
                PCWSTR(wide.as_ptr()),
                ENUM_CURRENT_SETTINGS,
                &mut mode,
                Default::default(),
            );
            if !ok.as_bool() {
                return Err(ChoshiError::Win32(format!(
                    "no current mode for {device_name}"
                )));
            }
            mode.dmPelsWidth = width;
            mode.dmPelsHeight = height;
            if refresh_hz > 0 {
                mode.dmDisplayFrequency = refresh_hz;
                mode.dmFields |= DM_DISPLAYFREQUENCY;
            }
            mode.dmFields |= DM_PELSWIDTH | DM_PELSHEIGHT;
            let result = ChangeDisplaySettingsExW(
                PCWSTR(wide.as_ptr()),
                Some(&mode as *const DEVMODEW),
                None,
                CDS_UPDATEREGISTRY | CDS_GLOBAL | CDS_RESET,
                None,
            );
            if result != DISP_CHANGE_SUCCESSFUL {
                return Err(ChoshiError::Win32(format!(
                    "ChangeDisplaySettingsExW({device_name}, {width}x{height}@{refresh_hz}) -> {:?}",
                    result
                )));
            }
        }
        Ok(())
    }
}

#[cfg(not(target_os = "windows"))]
mod imp {
    use super::MonitorInfo;
    use crate::{ChoshiError, Result};

    pub fn enumerate() -> Vec<MonitorInfo> {
        Vec::new()
    }

    pub fn set_resolution(
        _device_name: &str,
        _width: u32,
        _height: u32,
        _refresh_hz: u32,
    ) -> Result<()> {
        Err(ChoshiError::Unsupported("display mode switch"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn monitor(id: &str, width: u32, height: u32, primary: bool) -> MonitorInfo {
        MonitorInfo {
            device_name: format!("\\\\.\\DISPLAY{id}"),
            device_string: "Choshi Virtual Display".to_owned(),
            hardware_id: id.to_owned(),
            width,
            height,
            refresh_hz: 60,
            primary,
        }
    }

    #[test]
    fn hardware_id_match_is_case_insensitive_and_substring_safe() {
        assert!(matches_hardware_id("MONITOR\\CHOSHI_VDD_01\\{abc}", CHOSHI_VDD_ID));
        assert!(matches_hardware_id("choshi_vdd_01", CHOSHI_VDD_ID));
        assert!(!matches_hardware_id("MONITOR\\DEL\\1234", CHOSHI_VDD_ID));
        assert!(!matches_hardware_id("CHOSHI_VDD_01", ""));
    }

    #[test]
    fn lock_prefers_hardware_id_over_panel_size() {
        let monitors = [
            monitor("MONITOR\\DEL\\1", PANEL_WIDTH, PANEL_HEIGHT, true),
            monitor("MONITOR\\CHOSHI_VDD_01\\2", 1920, 1200, false),
        ];
        let target = choose_target(&monitors, Some(CHOSHI_VDD_ID)).expect("target");
        assert_eq!(target.device_name, "\\\\.\\DISPLAYMONITOR\\CHOSHI_VDD_01\\2");
        assert_eq!(target.width, 1920);
    }

    #[test]
    fn lock_falls_back_to_native_panel_and_never_guesses() {
        let monitors = [
            monitor("MONITOR\\DEL\\1", 1920, 1080, true),
            monitor("MONITOR\\CHOSHI_VDD_01\\2", PANEL_WIDTH, PANEL_HEIGHT, false),
        ];
        let target = choose_target(&monitors, Some("MISSING")).expect("panel fallback");
        assert!(target.is_panel());

        let no_panel = [monitor("MONITOR\\DEL\\1", 1920, 1080, true)];
        assert_eq!(choose_target(&no_panel, None), None);
    }

    #[test]
    fn presets_cover_native_and_lower_16_10_modes() {
        assert_eq!(preset_by_label("2560x1600").map(|p| p.width), Some(2560));
        assert_eq!(preset_for_size(2560, 1600).height, 1600);
        assert_eq!(preset_for_size(2400, 1500).height, 1200);
        assert_eq!(preset_for_size(1024, 600).height, 800);
    }

    #[test]
    fn monitor_json_carries_the_lock_target() {
        let json = monitors_json();
        let value: serde_json::Value = serde_json::from_str(&json).expect("json");
        assert_eq!(value["preferred_id"], CHOSHI_VDD_ID);
        assert_eq!(value["panel"]["width"], PANEL_WIDTH);
        assert_eq!(value["presets"].as_array().map(|a| a.len()), Some(3));
    }

    fn names(values: &[&str]) -> Vec<String> {
        values.iter().map(|value| (*value).to_owned()).collect()
    }

    #[test]
    fn anchors_are_inert_until_the_link_enables_them() {
        let mut anchors = DisplayAnchors::new();
        assert_eq!(anchors.order(&names(&["A", "B"])), vec![0, 1]);
        anchors.set_enabled(true);
        assert_eq!(anchors.order(&names(&["A", "B"])), vec![0, 1]);
        anchors.set_enabled(false);
        assert_eq!(anchors.order(&names(&["B", "A"])), vec![0, 1]);
    }

    #[test]
    fn a_new_monitor_is_appended_without_shifting_the_tablet() {
        let mut anchors = DisplayAnchors::new();
        anchors.set_enabled(true);
        assert_eq!(anchors.order(&names(&[r"\\.\DISPLAY1"])), vec![0]);
        assert_eq!(
            anchors.order(&names(&[r"\\.\DISPLAY2", r"\\.\DISPLAY1"])),
            vec![1, 0],
            "the tablet keeps slot 0 when an external display appears first"
        );
        assert_eq!(
            anchors.order(&names(&[r"\\.\DISPLAY1", r"\\.\DISPLAY2"])),
            vec![0, 1],
            "both anchored displays keep their slots after a renumber"
        );
    }

    #[test]
    fn an_unplugged_monitor_leaves_its_slot_to_the_remaining_list() {
        let mut anchors = DisplayAnchors::new();
        anchors.set_enabled(true);
        anchors.order(&names(&["A", "B", "C"]));
        assert_eq!(anchors.order(&names(&["B", "C"])), vec![0, 1]);
        assert_eq!(
            anchors.order(&names(&["C", "B"])),
            vec![1, 0],
            "a later renumber keeps B in slot 0 and C in slot 1"
        );
    }

    #[test]
    fn anchored_index_resolves_the_published_slot() {
        let mut anchors = DisplayAnchors::new();
        anchors.set_enabled(true);
        anchors.order(&names(&["VDD"]));
        assert_eq!(anchors.index(&names(&["HDMI", "VDD"]), 0), 1);
        assert_eq!(anchors.index(&names(&["HDMI", "VDD"]), 1), 0);
    }

    fn monitor_at(device: &str, hardware_id: &str, width: u32, height: u32) -> MonitorInfo {
        MonitorInfo {
            device_name: device.to_owned(),
            device_string: String::new(),
            hardware_id: hardware_id.to_owned(),
            width,
            height,
            refresh_hz: 60,
            primary: false,
        }
    }

    #[test]
    fn capture_names_resolve_to_hardware_ids() {
        let monitors = [
            monitor_at(
                r"\\.\DISPLAY1",
                r"MONITOR\CHOSHI_VDD_01\1",
                PANEL_WIDTH,
                PANEL_HEIGHT,
            ),
            monitor_at(r"\\.\DISPLAY2", r"MONITOR\DEL\2", 1920, 1080),
            monitor_at(r"\\.\DISPLAY3", "", 1280, 720),
        ];
        let keys = identities_from(
            &names(&[r"\\.\DISPLAY1", r"\\.\DISPLAY2", r"\\.\DISPLAY3"]),
            &monitors,
        );
        assert_eq!(
            keys,
            names(&[
                r"MONITOR\CHOSHI_VDD_01\1",
                r"MONITOR\DEL\2",
                r"\\.\DISPLAY3",
            ])
        );
    }

    #[test]
    fn hardware_ids_keep_an_anchor_across_a_device_renumber() {
        let before = [
            monitor_at(
                r"\\.\DISPLAY1",
                r"MONITOR\CHOSHI_VDD_01\1",
                PANEL_WIDTH,
                PANEL_HEIGHT,
            ),
            monitor_at(r"\\.\DISPLAY2", r"MONITOR\DEL\2", 1920, 1080),
        ];
        let first = identities_from(&names(&[r"\\.\DISPLAY1", r"\\.\DISPLAY2"]), &before);
        let mut anchors = DisplayAnchors::new();
        anchors.set_enabled(true);
        assert_eq!(anchors.order(&first), vec![0, 1]);

        let after = [
            monitor_at(r"\\.\DISPLAY1", r"MONITOR\DEL\2", 1920, 1080),
            monitor_at(
                r"\\.\DISPLAY2",
                r"MONITOR\CHOSHI_VDD_01\1",
                PANEL_WIDTH,
                PANEL_HEIGHT,
            ),
        ];
        let second = identities_from(&names(&[r"\\.\DISPLAY1", r"\\.\DISPLAY2"]), &after);
        assert_eq!(
            anchors.order(&second),
            vec![1, 0],
            "the tablet stays in slot 0 although Windows gave it a new device name"
        );
        assert_eq!(anchors.index(&second, 0), 1);
    }

    #[test]
    fn the_tablet_takes_slot_zero_when_it_appears_late() {
        let mut anchors = DisplayAnchors::new();
        anchors.set_enabled(true);
        assert_eq!(anchors.order(&names(&[r"MONITOR\DEL\2"])), vec![0]);

        let with_tablet = names(&[r"MONITOR\DEL\2", r"MONITOR\CHOSHI_VDD_01\1"]);
        assert_eq!(
            anchors.order(&with_tablet),
            vec![1, 0],
            "the wired link always captures the tablet"
        );

        assert_eq!(
            anchors.order(&names(&[r"MONITOR\CHOSHI_VDD_01\1", r"MONITOR\DEL\2",])),
            vec![0, 1],
            "the late insertion happens once"
        );
    }
}
