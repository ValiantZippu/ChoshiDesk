//! USB link-speed inspection.
//!
//! A cheap cable silently negotiates USB 2.0 and then saturates at ~30 Mbps,
//! which reads as "the stream keeps dropping frames". Instead of guessing, we
//! ask the hub itself: `IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2`
//! reports whether the device is actually operating at SuperSpeed, and the
//! older `..._EX` IOCTL reports the high/full/low speed for USB 2.0 links.
//!
//! The result drives the encoder cap, so a USB 2.0 cable is held to
//! [`UsbLinkSpeed::recommended_bitrate_kbps`] instead of being pushed until it
//! fails.

use serde::Serialize;

/// Negotiated USB link speed of the connected tablet.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum UsbLinkSpeed {
    Low,
    Full,
    High,
    SuperSpeed,
    SuperSpeedPlus,
    Unknown,
}

impl UsbLinkSpeed {
    /// Human label shown in the UI telemetry badge.
    pub fn label(self) -> &'static str {
        match self {
            Self::Low => "USB 1.1 Low-Speed",
            Self::Full => "USB 1.1 Full-Speed",
            Self::High => "USB 2.0 High-Speed",
            Self::SuperSpeed => "USB 3.1 Gen 1 SuperSpeed",
            Self::SuperSpeedPlus => "USB 3.1 Gen 2 SuperSpeed+",
            Self::Unknown => "USB link unknown",
        }
    }

    /// Raw signalling rate in Mbps.
    pub fn signaling_mbps(self) -> u32 {
        match self {
            Self::Low => 1,
            Self::Full => 12,
            Self::High => 480,
            Self::SuperSpeed => 5_000,
            Self::SuperSpeedPlus => 10_000,
            Self::Unknown => 0,
        }
    }

    /// Encoder ceiling for this link, in kbps.
    ///
    /// USB 2.0 High-Speed carries roughly 30 Mbps of usable isochronous
    /// payload after protocol overhead, so 22 Mbps keeps a keyframe burst from
    /// queueing ahead of live input. SuperSpeed links are capped at 55 Mbps,
    /// which is the point where the tablet decoder, not the cable, becomes the
    /// limit.
    pub fn recommended_bitrate_kbps(self) -> u32 {
        match self {
            Self::Low | Self::Full => 4_000,
            Self::High => 22_000,
            Self::SuperSpeed | Self::SuperSpeedPlus => 55_000,
            Self::Unknown => 8_000,
        }
    }
}

/// One device found on a USB hub port.
#[derive(Debug, Clone, Serialize)]
pub struct UsbDeviceLink {
    pub vendor_id: u16,
    pub product_id: u16,
    /// Device interface path of the hub the device hangs off.
    pub hub_path: String,
    pub port: u32,
    pub speed: UsbLinkSpeed,
    /// True when the vendor ID belongs to a known Android OEM.
    pub is_android: bool,
}

/// Result of one inspection pass.
#[derive(Debug, Clone, Serialize)]
pub struct UsbInspection {
    pub supported: bool,
    pub devices: Vec<UsbDeviceLink>,
    pub android: Option<UsbDeviceLink>,
    pub note: String,
}

/// Android OEM vendor IDs that a Samsung tablet in MTP/ADB mode can report.
pub const ANDROID_VENDOR_IDS: &[u16] = &[
    0x04E8, // Samsung
    0x18D1, // Google / Pixel / AOSP
    0x2717, // Xiaomi
    0x12D1, // Huawei
    0x22B8, // Motorola
    0x0FCE, // Sony
    0x1004, // LG
    0x2916, // OnePlus
    0x2A70, // OPPO / Realme
    0x2D95, // vivo
    0x05C6, // Qualcomm reference
    0x0E8D, // MediaTek reference
];

pub fn is_android_vendor(vendor_id: u16) -> bool {
    ANDROID_VENDOR_IDS.contains(&vendor_id)
}

#[cfg(target_os = "windows")]
pub fn is_supported() -> bool {
    true
}

#[cfg(not(target_os = "windows"))]
pub fn is_supported() -> bool {
    false
}

#[cfg(target_os = "windows")]
pub fn inspect() -> UsbInspection {
    windows_impl::inspect()
}

#[cfg(not(target_os = "windows"))]
pub fn inspect() -> UsbInspection {
    UsbInspection {
        supported: false,
        devices: Vec::new(),
        android: None,
        note: "USB link inspection uses Windows hub IOCTLs and is unavailable on this platform"
            .to_owned(),
    }
}

pub fn inspect_json() -> String {
    match serde_json::to_string(&inspect()) {
        Ok(json) => json,
        Err(err) => {
            log::error!("failed to serialize USB inspection: {err}");
            r#"{"supported":false,"devices":[],"android":null,"note":"serialization failed"}"#
                .to_owned()
        }
    }
}

#[cfg(target_os = "windows")]
mod windows_impl {
    use super::{is_android_vendor, UsbDeviceLink, UsbInspection, UsbLinkSpeed};
    use std::ffi::c_void;
    use std::mem::{size_of, zeroed};
    use windows::core::PCWSTR;
    use windows::Win32::Devices::DeviceAndDriverInstallation::{
        SetupDiDestroyDeviceInfoList, SetupDiEnumDeviceInterfaces, SetupDiGetClassDevsW,
        SetupDiGetDeviceInterfaceDetailW, DIGCF_DEVICEINTERFACE, DIGCF_PRESENT,
        SP_DEVICE_INTERFACE_DATA, SP_DEVICE_INTERFACE_DETAIL_DATA_W,
    };
    use windows::Win32::Devices::Usb::{
        GUID_DEVINTERFACE_USB_HUB, IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX,
        IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2, IOCTL_USB_GET_NODE_INFORMATION,
        USB_NODE_CONNECTION_INFORMATION_EX, USB_NODE_INFORMATION, USB_PIPE_INFO,
    };
    use windows::Win32::Foundation::{CloseHandle, GENERIC_READ, GENERIC_WRITE, HANDLE};
    use windows::Win32::Storage::FileSystem::{
        CreateFileW, FILE_ATTRIBUTE_NORMAL, FILE_SHARE_READ, FILE_SHARE_WRITE, OPEN_EXISTING,
    };
    use windows::Win32::System::IO::DeviceIoControl;

    /// Enough room for every pipe a single hub port can expose.
    const MAX_PIPES: usize = 32;

    /// Bit 0: operating at SuperSpeed or higher. Bit 1: SuperSpeed+ (10 Gbps).
    const FLAG_SUPERSPEED_OR_HIGHER: u32 = 1 << 0;
    const FLAG_SUPERSPEED_PLUS: u32 = 1 << 1;

    /// `USB_PROTOCOLS_ALL`: ask the hub to report every protocol it supports.
    const USB_PROTOCOLS_ALL: u32 = 0b111;

    pub fn inspect() -> UsbInspection {
        let mut devices = Vec::new();
        let hubs = hub_paths();
        if hubs.is_empty() {
            return UsbInspection {
                supported: true,
                devices,
                android: None,
                note: "no USB hubs were enumerated".to_owned(),
            };
        }
        for path in &hubs {
            match open_hub(path) {
                Ok(hub) => {
                    collect_hub_devices(hub, path, &mut devices);
                    unsafe {
                        let _ = CloseHandle(hub);
                    }
                }
                Err(err) => {
                    log::trace!(
                        "cannot open USB hub {}: {err}",
                        String::from_utf16_lossy(path)
                    );
                }
            }
        }
        let android = devices.iter().find(|d| d.is_android).cloned();
        let note = match &android {
            Some(device) => format!(
                "{} on port {} — {} ({} Mbps cap)",
                device.speed.label(),
                device.port,
                format_id(device.vendor_id, device.product_id),
                device.speed.recommended_bitrate_kbps() / 1000
            ),
            None => "no Android device is attached to a USB port".to_owned(),
        };
        UsbInspection {
            supported: true,
            devices,
            android,
            note,
        }
    }

    fn format_id(vendor_id: u16, product_id: u16) -> String {
        format!("{vendor_id:04X}:{product_id:04X}")
    }

    fn hub_paths() -> Vec<Vec<u16>> {
        let mut paths = Vec::new();
        unsafe {
            let dev_info = match SetupDiGetClassDevsW(
                Some(&GUID_DEVINTERFACE_USB_HUB),
                PCWSTR::null(),
                None,
                DIGCF_PRESENT | DIGCF_DEVICEINTERFACE,
            ) {
                Ok(handle) => handle,
                Err(err) => {
                    log::trace!("SetupDiGetClassDevsW(USB_HUB) failed: {err}");
                    return paths;
                }
            };
            let mut index = 0u32;
            loop {
                let mut iface: SP_DEVICE_INTERFACE_DATA = zeroed();
                iface.cbSize = size_of::<SP_DEVICE_INTERFACE_DATA>() as u32;
                if SetupDiEnumDeviceInterfaces(
                    dev_info,
                    None,
                    &GUID_DEVINTERFACE_USB_HUB,
                    index,
                    &mut iface,
                )
                .is_err()
                {
                    break;
                }
                index += 1;

                let mut required = 0u32;
                let _ = SetupDiGetDeviceInterfaceDetailW(
                    dev_info,
                    &iface,
                    None,
                    0,
                    Some(&mut required),
                    None,
                );
                if required == 0 {
                    continue;
                }
                let mut raw = vec![0u8; required as usize];
                let detail = raw.as_mut_ptr() as *mut SP_DEVICE_INTERFACE_DETAIL_DATA_W;
                (*detail).cbSize = size_of::<SP_DEVICE_INTERFACE_DETAIL_DATA_W>() as u32;
                if SetupDiGetDeviceInterfaceDetailW(
                    dev_info,
                    &iface,
                    Some(detail),
                    required,
                    None,
                    None,
                )
                .is_err()
                {
                    continue;
                }
                // `SP_DEVICE_INTERFACE_DETAIL_DATA_W` is packed, so taking a
                // reference to `DevicePath` is UB; address it as a raw pointer.
                let path_ptr = std::ptr::addr_of!((*detail).DevicePath) as *const u16;
                let mut len = 0usize;
                while *path_ptr.add(len) != 0 {
                    len += 1;
                }
                paths.push(std::slice::from_raw_parts(path_ptr, len + 1).to_vec());
            }
            let _ = SetupDiDestroyDeviceInfoList(dev_info);
        }
        paths
    }

    fn open_hub(path: &[u16]) -> windows::core::Result<HANDLE> {
        unsafe {
            CreateFileW(
                PCWSTR(path.as_ptr()),
                (GENERIC_READ | GENERIC_WRITE).0,
                FILE_SHARE_READ | FILE_SHARE_WRITE,
                None,
                OPEN_EXISTING,
                FILE_ATTRIBUTE_NORMAL,
                None,
            )
        }
    }

    fn collect_hub_devices(hub: HANDLE, path: &[u16], devices: &mut Vec<UsbDeviceLink>) {
        let ports = match hub_port_count(hub) {
            Some(count) => count,
            None => return,
        };
        let hub_path = String::from_utf16_lossy(&path[..path.len().saturating_sub(1)]);
        for port in 1..=u32::from(ports) {
            if let Some(device) = read_port(hub, port, &hub_path) {
                devices.push(device);
            }
        }
    }

    fn hub_port_count(hub: HANDLE) -> Option<u8> {
        let mut info: USB_NODE_INFORMATION = unsafe { zeroed() };
        let mut returned = 0u32;
        let ok = unsafe {
            DeviceIoControl(
                hub,
                IOCTL_USB_GET_NODE_INFORMATION,
                None,
                0,
                Some(&mut info as *mut _ as *mut c_void),
                size_of::<USB_NODE_INFORMATION>() as u32,
                Some(&mut returned),
                None,
            )
        };
        if ok.is_err() {
            log::trace!("IOCTL_USB_GET_NODE_INFORMATION failed: {ok:?}");
            return None;
        }
        let ports = unsafe { info.u.HubInformation.HubDescriptor.bNumberOfPorts };
        (ports > 0).then_some(ports)
    }

    fn read_port(hub: HANDLE, port: u32, hub_path: &str) -> Option<UsbDeviceLink> {
        let struct_size = size_of::<USB_NODE_CONNECTION_INFORMATION_EX>();
        let pipe_size = size_of::<USB_PIPE_INFO>();
        let buffer_size = struct_size + (MAX_PIPES - 1) * pipe_size;
        let mut buffer = vec![0u8; buffer_size];
        buffer[0..4].copy_from_slice(&port.to_ne_bytes());

        let mut returned = 0u32;
        let result = unsafe {
            DeviceIoControl(
                hub,
                IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX,
                Some(buffer.as_ptr() as *const c_void),
                buffer_size as u32,
                Some(buffer.as_mut_ptr() as *mut c_void),
                buffer_size as u32,
                Some(&mut returned),
                None,
            )
        };
        if result.is_err() {
            log::trace!("IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX port {port} failed");
            return None;
        }

        let info = unsafe { &*(buffer.as_ptr() as *const USB_NODE_CONNECTION_INFORMATION_EX) };
        let vendor_id = info.DeviceDescriptor.idVendor;
        let product_id = info.DeviceDescriptor.idProduct;
        if vendor_id == 0 && product_id == 0 {
            return None;
        }
        let speed = read_port_speed(hub, port).unwrap_or_else(|| speed_from_legacy(info.Speed));
        Some(UsbDeviceLink {
            vendor_id,
            product_id,
            hub_path: hub_path.to_owned(),
            port,
            speed,
            is_android: is_android_vendor(vendor_id),
        })
    }

    fn speed_from_legacy(speed: u8) -> UsbLinkSpeed {
        match speed {
            0 => UsbLinkSpeed::Low,
            1 => UsbLinkSpeed::Full,
            2 => UsbLinkSpeed::High,
            _ => UsbLinkSpeed::Unknown,
        }
    }

    /// Query the V2 IOCTL. The payload is 16 bytes on every Windows version,
    /// so it is filled as raw bytes rather than through the bitfield unions.
    fn read_port_speed(hub: HANDLE, port: u32) -> Option<UsbLinkSpeed> {
        let mut buffer = [0u8; 16];
        buffer[0..4].copy_from_slice(&port.to_ne_bytes());
        buffer[4..8].copy_from_slice(&(16u32).to_ne_bytes());
        buffer[8..12].copy_from_slice(&USB_PROTOCOLS_ALL.to_ne_bytes());

        let mut returned = 0u32;
        let result = unsafe {
            DeviceIoControl(
                hub,
                IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2,
                Some(buffer.as_ptr() as *const c_void),
                16,
                Some(buffer.as_mut_ptr() as *mut c_void),
                16,
                Some(&mut returned),
                None,
            )
        };
        if result.is_err() {
            return None;
        }
        let flags = u32::from_ne_bytes([buffer[12], buffer[13], buffer[14], buffer[15]]);
        if flags & FLAG_SUPERSPEED_PLUS != 0 {
            Some(UsbLinkSpeed::SuperSpeedPlus)
        } else if flags & FLAG_SUPERSPEED_OR_HIGHER != 0 {
            Some(UsbLinkSpeed::SuperSpeed)
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn usb2_cap_keeps_headroom_for_keyframes() {
        assert_eq!(UsbLinkSpeed::High.recommended_bitrate_kbps(), 22_000);
        assert!(UsbLinkSpeed::SuperSpeed.recommended_bitrate_kbps() >= 55_000);
    }

    #[test]
    fn samsung_vendor_is_android() {
        assert!(is_android_vendor(0x04E8));
        assert!(!is_android_vendor(0x046D));
    }
}
