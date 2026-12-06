//! Hardware-ID monitor lock for the wired second screen.
//!
//! A numeric monitor index is not stable: plugging in an HDMI or USB-C display
//! reorders the list and the tablet stream jumps to the wrong panel. This
//! module identifies the target by its PnP hardware ID (`CHOSHI_VDD_01` in the
//! virtual-display EDID) and only falls back to a panel-size match when the
//! preferred ID is absent.
//!
//! The resolution helpers drive `ChangeDisplaySettingsExW` with modes scaled
//! from the panel the device reported, so a 20:9 phone or a 4:3 tablet gets its
//! own shape instead of the old fixed 16:10 list. Each claimed device maps to
//! the virtual display instance at its slot (0-3).

use serde::Serialize;

use crate::{
    panel::{PanelMetrics, PanelMode, DEFAULT_REFRESH_HZ, MIN_MODE_HEIGHT, MIN_MODE_WIDTH},
    session::{DeviceClaim, MAX_DEVICES},
};

/// Hardware ID embedded in the Choshi virtual display's EDID.
pub const CHOSHI_VDD_ID: &str = "CHOSHI_VDD_01";

/// Fallback panel size for a device that has not reported metrics yet (the
/// Galaxy Tab S5e). The native mode arrives over the express lane.
pub const PANEL_WIDTH: u32 = 2560;
pub const PANEL_HEIGHT: u32 = 1600;

/// One selectable mode for a specific panel.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ResolutionPreset {
    pub width: u32,
    pub height: u32,
    pub refresh_hz: u32,
    pub label: String,
}

/// The mode published when a device has not reported its panel yet.
pub fn default_mode() -> PanelMode {
    PanelMode {
        width: PANEL_WIDTH,
        height: PANEL_HEIGHT,
        density_dpi: 0,
        refresh_hz: DEFAULT_REFRESH_HZ,
    }
}

/// Native, three-quarter and half-size modes for one panel, preserving its
/// aspect. The native mode is first so the UI offers the exact panel first.
pub fn presets_for(panel: Option<&PanelMetrics>) -> Vec<ResolutionPreset> {
    let mode = panel.map(PanelMetrics::mode).unwrap_or_else(default_mode);
    let mut presets = Vec::with_capacity(3);
    for (numerator, denominator) in [(1u64, 1u64), (3, 4), (1, 2)] {
        let width = (mode.width as u64 * numerator / denominator) as u32;
        let height = (mode.height as u64 * numerator / denominator) as u32;
        if width < MIN_MODE_WIDTH || height < MIN_MODE_HEIGHT {
            continue;
        }
        if presets
            .iter()
            .any(|preset: &ResolutionPreset| preset.width == width && preset.height == height)
        {
            continue;
        }
        presets.push(ResolutionPreset {
            width,
            height,
            refresh_hz: mode.refresh_hz,
            label: format!("{width}x{height}"),
        });
    }
    presets
}

/// The three fallback modes, kept for callers that have no panel yet.
pub fn default_presets() -> Vec<ResolutionPreset> {
    presets_for(None)
}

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

    /// True when this monitor is the tablet panel at its fallback native size.
    pub fn is_panel(&self) -> bool {
        self.width == PANEL_WIDTH && self.height == PANEL_HEIGHT
    }

    /// True when the monitor currently runs at exactly this mode.
    pub fn is_mode(&self, mode: PanelMode) -> bool {
        self.width == mode.width && self.height == mode.height
    }
}

/// One claimed device's view of the display engine: the registry identity, the
/// mode its panel reported, and the virtual display instance reserved for its
/// slot.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct DeviceDisplayTarget {
    pub serial: String,
    pub slot: usize,
    pub display_instance: usize,
    pub video_port: u16,
    pub input_port: u16,
    pub panel: Option<PanelMetrics>,
    pub mode: PanelMode,
    pub aspect: String,
    pub presets: Vec<ResolutionPreset>,
    pub target: Option<MonitorInfo>,
}

/// Case-insensitive containment check used by [`MonitorInfo::matches_hardware_id`].
pub fn matches_hardware_id(hardware_id: &str, wanted: &str) -> bool {
    let wanted = wanted.trim();
    !wanted.is_empty()
        && hardware_id
            .to_ascii_lowercase()
            .contains(&wanted.to_ascii_lowercase())
}

fn hardware_candidates(monitors: &[MonitorInfo], preferred: Option<&str>) -> Vec<MonitorInfo> {
    let Some(preferred) = preferred else {
        return Vec::new();
    };
    monitors
        .iter()
        .filter(|monitor| monitor.matches_hardware_id(preferred))
        .cloned()
        .collect()
}

fn panel_candidates(monitors: &[MonitorInfo], mode: PanelMode) -> Vec<MonitorInfo> {
    monitors
        .iter()
        .filter(|monitor| monitor.is_mode(mode))
        .cloned()
        .collect()
}

/// Picks the monitor to stream. The preferred hardware ID wins; otherwise the
/// first monitor at the fallback panel size is used. Returns `None` rather than
/// guessing when neither is present.
pub fn choose_target(monitors: &[MonitorInfo], preferred: Option<&str>) -> Option<MonitorInfo> {
    let candidates = hardware_candidates(monitors, preferred);
    candidates
        .first()
        .cloned()
        .or_else(|| monitors.iter().find(|monitor| monitor.is_panel()).cloned())
}

/// Maps one registry slot to its virtual display instance. Instances that share
/// the Choshi hardware ID are taken in enumeration order, so slot 0 is the
/// first virtual display and slot 3 the fourth. When no instance carries the
/// ID, the device's own native mode is matched instead.
pub fn choose_target_for_slot(
    monitors: &[MonitorInfo],
    preferred: Option<&str>,
    panel: Option<&PanelMetrics>,
    slot: usize,
) -> Option<MonitorInfo> {
    let hardware = hardware_candidates(monitors, preferred);
    if !hardware.is_empty() {
        return hardware.get(slot).cloned();
    }
    let mode = panel.map(PanelMetrics::mode).unwrap_or_else(default_mode);
    panel_candidates(monitors, mode).get(slot).cloned()
}

/// Builds one target per claimed device. Slots are the registry's, so releasing
/// device 1 leaves device 2 on instance 2 rather than shifting it to instance 1.
pub fn device_targets(
    monitors: &[MonitorInfo],
    claims: &[DeviceClaim],
) -> Vec<DeviceDisplayTarget> {
    let hardware = hardware_candidates(monitors, Some(CHOSHI_VDD_ID));
    claims
        .iter()
        .map(|claim| {
            let panel = claim.panel.clone();
            let mode = panel
                .as_ref()
                .map(PanelMetrics::mode)
                .unwrap_or_else(default_mode);
            let target = if !hardware.is_empty() {
                hardware.get(claim.slot).cloned()
            } else {
                panel_candidates(monitors, mode).get(claim.slot).cloned()
            };
            DeviceDisplayTarget {
                serial: claim.serial.clone(),
                slot: claim.slot,
                display_instance: claim.display_instance(),
                video_port: claim.video_port,
                input_port: claim.input_port,
                aspect: panel
                    .as_ref()
                    .map(PanelMetrics::aspect_label)
                    .unwrap_or_else(|| crate::panel::aspect_label(mode.width, mode.height)),
                panel,
                mode,
                presets: presets_for(claim.panel.as_ref()),
                target,
            }
        })
        .collect()
}

/// Keeps each published display index bound to the physical monitor it first
/// advertised, so plugging in an HDMI or USB-C display appends instead of
/// shifting the tablet's index out from under a live stream.
///
/// The anchor is the PnP hardware ID when the live monitor list provides one,
/// and the Windows device name (`\\.\DISPLAY2`) otherwise. Capture and the
/// published list therefore both keep following the same panel even when
/// Windows renumbers its device names. Every virtual display compacts to the
/// front in its original order, so device slot 0-3 maps to display 0-3 even
/// when the instances appear one at a time. Anchoring is inert until the wired
/// link enables it.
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
    /// enumeration order. Each virtual display is inserted ahead of the
    /// physical monitors the first time it appears, including when it is
    /// attached after the link started.
    pub fn order(&mut self, keys: &[String]) -> Vec<usize> {
        let slots = keys.len();
        if !self.enabled {
            self.keys.clear();
            return (0..slots).collect();
        }
        self.anchor_virtual_displays_first(keys);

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

    /// Keeps every virtual display ahead of the physical monitors. Instances
    /// already anchored keep their relative order; a newly attached instance
    /// joins at the end of that group, so a late slot 1 does not displace the
    /// established slot 0.
    fn anchor_virtual_displays_first(&mut self, keys: &[String]) {
        let mut virtual_keys: Vec<String> = self
            .keys
            .iter()
            .flatten()
            .filter(|key| matches_hardware_id(key, CHOSHI_VDD_ID))
            .cloned()
            .collect();
        for key in keys {
            if matches_hardware_id(key, CHOSHI_VDD_ID)
                && !virtual_keys.iter().any(|existing| existing == key)
            {
                virtual_keys.push(key.clone());
            }
        }
        if virtual_keys.is_empty() {
            return;
        }
        let physical = self
            .keys
            .iter()
            .flatten()
            .filter(|key| !matches_hardware_id(key, CHOSHI_VDD_ID))
            .cloned();
        self.keys = virtual_keys.into_iter().chain(physical).map(Some).collect();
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

/// Resolves a fallback preset by its display label (`2560x1600`, ...).
pub fn preset_by_label(label: &str) -> Option<ResolutionPreset> {
    default_presets()
        .into_iter()
        .find(|preset| preset.label == label)
}

fn nearest_preset(presets: &[ResolutionPreset], width: u32, height: u32) -> ResolutionPreset {
    if let Some(exact) = presets
        .iter()
        .find(|preset| preset.width == width && preset.height == height)
    {
        return exact.clone();
    }
    presets
        .iter()
        .filter(|preset| preset.width <= width && preset.height <= height)
        .max_by_key(|preset| preset.width)
        .or_else(|| presets.last())
        .expect("presets are never empty")
        .clone()
}

/// Resolves a preset by exact mode, or the nearest fallback preset at or below
/// the requested size so an unsupported mode still lands on the panel.
pub fn preset_for_size(width: u32, height: u32) -> ResolutionPreset {
    nearest_preset(&default_presets(), width, height)
}

/// Resolves the same choice against the modes actually offered by one device.
pub fn preset_for_panel(panel: Option<&PanelMetrics>, width: u32, height: u32) -> ResolutionPreset {
    nearest_preset(&presets_for(panel), width, height)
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

/// Locks onto the virtual display instance reserved for one claimed device.
pub fn lock_target_for_serial(serial: &str) -> Option<MonitorInfo> {
    let claim = crate::session::get(serial)?;
    choose_target_for_slot(
        &enumerate(),
        Some(CHOSHI_VDD_ID),
        claim.panel.as_ref(),
        claim.slot,
    )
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

/// JSON snapshot for the desktop link card. `devices` carries one entry per
/// claimed serial with its own panel mode, presets and virtual display target.
pub fn monitors_json() -> String {
    let monitors = enumerate();
    let claims = crate::session::claims();
    let targets = device_targets(&monitors, &claims);
    let primary = targets.first();
    let panel = primary.and_then(|target| target.panel.clone());
    let mode = panel
        .as_ref()
        .map(PanelMetrics::mode)
        .unwrap_or_else(default_mode);
    let target = primary
        .and_then(|target| target.target.clone())
        .or_else(|| choose_target(&monitors, Some(CHOSHI_VDD_ID)));
    let presets = presets_for(panel.as_ref());
    serde_json::json!({
        "supported": is_supported(),
        "preferred_id": CHOSHI_VDD_ID,
        "max_devices": MAX_DEVICES,
        "panel": {
            "width": mode.width,
            "height": mode.height,
            "density_dpi": mode.density_dpi,
            "rotation": panel.as_ref().map(|panel| panel.rotation).unwrap_or(0),
            "aspect": panel
                .as_ref()
                .map(PanelMetrics::aspect_label)
                .unwrap_or_else(|| crate::panel::aspect_label(mode.width, mode.height)),
            "reported": panel.is_some(),
        },
        "monitors": monitors,
        "target": target,
        "presets": presets,
        "devices": targets,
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
        let ok = unsafe { EnumDisplayDevicesW(PCWSTR(adapter_name.as_ptr()), 0, &mut monitor, 0) };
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
                primary: (adapter.StateFlags & DISPLAY_DEVICE_PRIMARY_DEVICE) != Default::default(),
            });
        }
        // A virtual display whose EDID is unreadable still advertises the
        // Amyuni device string; tag it so every instance joins the slot list.
        // A physical panel at the fallback size is kept as a last resort.
        for monitor in &mut monitors {
            if monitor.hardware_id.is_empty()
                && (monitor.width == PANEL_WIDTH && monitor.height == PANEL_HEIGHT
                    || looks_virtual(&monitor.device_string))
            {
                monitor.hardware_id = CHOSHI_VDD_ID.to_owned();
            }
        }
        monitors
    }

    fn looks_virtual(device_string: &str) -> bool {
        let label = device_string.to_ascii_lowercase();
        label.contains("choshi")
            || label.contains("mobile monitor")
            || label.contains("rustdeskidd")
    }

    pub fn set_resolution(
        device_name: &str,
        width: u32,
        height: u32,
        refresh_hz: u32,
    ) -> Result<()> {
        let wide: Vec<u16> = device_name
            .encode_utf16()
            .chain(std::iter::once(0))
            .collect();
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
        assert!(matches_hardware_id(
            "MONITOR\\CHOSHI_VDD_01\\{abc}",
            CHOSHI_VDD_ID
        ));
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
        assert_eq!(
            target.device_name,
            "\\\\.\\DISPLAYMONITOR\\CHOSHI_VDD_01\\2"
        );
        assert_eq!(target.width, 1920);
    }

    #[test]
    fn lock_falls_back_to_native_panel_and_never_guesses() {
        let monitors = [
            monitor("MONITOR\\DEL\\1", 1920, 1080, true),
            monitor(
                "MONITOR\\CHOSHI_VDD_01\\2",
                PANEL_WIDTH,
                PANEL_HEIGHT,
                false,
            ),
        ];
        let target = choose_target(&monitors, Some("MISSING")).expect("panel fallback");
        assert!(target.is_panel());

        let no_panel = [monitor("MONITOR\\DEL\\1", 1920, 1080, true)];
        assert_eq!(choose_target(&no_panel, None), None);
    }

    fn panel(width: u32, height: u32, rotation: u16) -> PanelMetrics {
        PanelMetrics {
            width_px: width,
            height_px: height,
            density_dpi: 264,
            rotation,
            is_foldable: false,
            fold_state: None,
        }
    }

    fn claim(serial: &str, slot: usize, panel: Option<PanelMetrics>) -> DeviceClaim {
        DeviceClaim {
            serial: serial.to_owned(),
            slot,
            video_port: crate::session::FIRST_VIDEO_PORT + 2 * slot as u16,
            input_port: crate::session::FIRST_INPUT_PORT + 2 * slot as u16,
            panel,
        }
    }

    #[test]
    fn presets_cover_native_and_lower_16_10_modes() {
        assert_eq!(preset_by_label("2560x1600").map(|p| p.width), Some(2560));
        assert_eq!(preset_for_size(2560, 1600).height, 1600);
        assert_eq!(preset_for_size(2400, 1500).height, 1200);
        assert_eq!(preset_for_size(1024, 600).height, 800);
    }

    #[test]
    fn presets_follow_the_reported_panel() {
        let phone = presets_for(Some(&panel(2400, 1080, 0)));
        assert_eq!(phone.len(), 3);
        assert_eq!((phone[0].width, phone[0].height), (2400, 1080));
        assert_eq!((phone[1].width, phone[1].height), (1800, 810));
        assert_eq!((phone[2].width, phone[2].height), (1200, 540));
        assert_eq!(phone[1].label, "1800x810");

        let portrait = presets_for(Some(&panel(1080, 2400, 0)));
        assert_eq!((portrait[0].width, portrait[0].height), (1080, 2400));

        let rotated = presets_for(Some(&panel(2400, 1080, 90)));
        assert_eq!((rotated[0].width, rotated[0].height), (1080, 2400));

        assert_eq!(
            preset_for_panel(Some(&panel(2400, 1080, 0)), 1600, 720).width,
            1200
        );
    }

    #[test]
    fn slots_map_to_distinct_virtual_displays() {
        let monitors = [
            monitor_at(
                r"\\.\DISPLAY1",
                r"MONITOR\CHOSHI_VDD_01\1",
                PANEL_WIDTH,
                PANEL_HEIGHT,
            ),
            monitor_at(r"\\.\DISPLAY2", r"MONITOR\CHOSHI_VDD_01\2", 2400, 1080),
            monitor_at(r"\\.\DISPLAY3", r"MONITOR\DEL\3", 1920, 1080),
        ];
        let claims = [
            claim("A", 0, Some(panel(PANEL_WIDTH, PANEL_HEIGHT, 0))),
            claim("B", 1, Some(panel(2400, 1080, 0))),
        ];
        let targets = device_targets(&monitors, &claims);
        assert_eq!(targets.len(), 2);
        assert_eq!(
            targets[0]
                .target
                .as_ref()
                .map(|target| target.device_name.as_str()),
            Some(r"\\.\DISPLAY1")
        );
        assert_eq!(
            targets[1]
                .target
                .as_ref()
                .map(|target| target.device_name.as_str()),
            Some(r"\\.\DISPLAY2")
        );
        assert_eq!(targets[0].display_instance, 1);
        assert_eq!(targets[1].display_instance, 2);
        assert_eq!(targets[0].aspect, "16:10");
        assert_eq!(targets[1].aspect, "20:9");
        assert_eq!(targets[1].presets[0].width, 2400);
    }

    #[test]
    fn a_device_without_the_vdd_id_matches_its_own_panel_size() {
        let monitors = [
            monitor_at(r"\\.\DISPLAY1", r"MONITOR\DEL\1", 1920, 1080),
            monitor_at(r"\\.\DISPLAY2", r"MONITOR\SAM\2", 2400, 1080),
        ];
        let target = choose_target_for_slot(
            &monitors,
            Some(CHOSHI_VDD_ID),
            Some(&panel(2400, 1080, 0)),
            0,
        )
        .expect("panel-size fallback");
        assert_eq!(target.device_name, r"\\.\DISPLAY2");
    }

    #[test]
    fn monitor_json_carries_the_lock_target() {
        let json = monitors_json();
        let value: serde_json::Value = serde_json::from_str(&json).expect("json");
        assert_eq!(value["preferred_id"], CHOSHI_VDD_ID);
        assert_eq!(value["panel"]["width"], PANEL_WIDTH);
        assert_eq!(value["max_devices"], MAX_DEVICES);
        assert_eq!(value["presets"].as_array().map(|a| a.len()), Some(3));
        assert!(value["devices"].is_array());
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

    #[test]
    fn multiple_virtual_displays_anchor_ahead_together() {
        let mut anchors = DisplayAnchors::new();
        anchors.set_enabled(true);
        assert_eq!(anchors.order(&names(&[r"MONITOR\DEL\2"])), vec![0]);

        let with_two = names(&[
            r"MONITOR\DEL\2",
            r"MONITOR\CHOSHI_VDD_01\1",
            r"MONITOR\CHOSHI_VDD_01\2",
        ]);
        assert_eq!(
            anchors.order(&with_two),
            vec![1, 2, 0],
            "both instances take display slots ahead of the physical monitor"
        );

        let reordered = names(&[
            r"MONITOR\CHOSHI_VDD_01\2",
            r"MONITOR\DEL\2",
            r"MONITOR\CHOSHI_VDD_01\1",
        ]);
        assert_eq!(
            anchors.order(&reordered),
            vec![2, 0, 1],
            "instance order stays stable across a renumber"
        );
    }
}
