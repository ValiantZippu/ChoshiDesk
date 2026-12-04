//! Synthetic pen, touch and HID injection.
//!
//! The tablet is not a mouse: a Samsung S-Pen reports 4096 pressure levels,
//! X/Y tilt, hover and a barrel button, and the panel reports ten independent
//! contacts. Windows only exposes those through
//! `InitializeSyntheticPointerDevice` + `InjectSyntheticPointerInput`, so that
//! is what this module drives.
//!
//! Physical keyboards, mice and drawing pads plugged into the tablet's USB-C
//! hub arrive as raw scancodes and relative deltas; those go through
//! `SendInput` so the desktop sees them exactly as if the device were plugged
//! into the PC.

use serde::Serialize;

use crate::{ChoshiError, Result};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MouseButton {
    Left,
    Right,
    Middle,
    Back,
    Forward,
}

/// One stylus sample, in physical screen pixels.
#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
pub struct PenSample {
    pub x: f64,
    pub y: f64,
    /// Native tablet pressure, 0..=4096.
    pub pressure: u16,
    /// Tilt in degrees, -90..=90.
    pub tilt_x: i32,
    pub tilt_y: i32,
    /// True while the pen is in range but not touching the glass.
    pub hover: bool,
    pub barrel: bool,
    pub eraser: bool,
}

impl Default for PenSample {
    fn default() -> Self {
        Self {
            x: 0.0,
            y: 0.0,
            pressure: 0,
            tilt_x: 0,
            tilt_y: 0,
            hover: true,
            barrel: false,
            eraser: false,
        }
    }
}

/// One contact of a multi-touch frame, in physical screen pixels.
#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
pub struct TouchSample {
    pub id: u32,
    pub x: f64,
    pub y: f64,
    /// Native tablet pressure, 0..=4096.
    pub pressure: u16,
    pub contact_width: f64,
    pub contact_height: f64,
}

impl TouchSample {
    pub fn new(id: u32, x: f64, y: f64) -> Self {
        Self {
            id,
            x,
            y,
            pressure: 1024,
            contact_width: 8.0,
            contact_height: 8.0,
        }
    }
}

pub fn is_supported() -> bool {
    cfg!(target_os = "windows")
}

pub fn injector() -> Result<PointerInjector> {
    PointerInjector::new()
}

pub struct PointerInjector {
    inner: imp::Injector,
}

impl PointerInjector {
    pub fn new() -> Result<Self> {
        Ok(Self {
            inner: imp::Injector::new()?,
        })
    }

    pub fn pen(&self, sample: &PenSample) -> Result<()> {
        self.inner.pen(sample)
    }

    pub fn pen_up(&self) -> Result<()> {
        self.inner.pen_up()
    }

    pub fn touch(&self, points: &[TouchSample]) -> Result<()> {
        self.inner.touch(points)
    }

    pub fn touch_up(&self) -> Result<()> {
        self.inner.touch_up()
    }

    pub fn mouse_delta(&self, dx: i32, dy: i32) -> Result<()> {
        self.inner.mouse_delta(dx, dy)
    }

    pub fn mouse_move_absolute(&self, x: i32, y: i32) -> Result<()> {
        self.inner.mouse_move_absolute(x, y)
    }

    pub fn mouse_button(&self, button: MouseButton, down: bool) -> Result<()> {
        self.inner.mouse_button(button, down)
    }

    pub fn wheel(&self, delta: i32) -> Result<()> {
        self.inner.wheel(delta)
    }

    pub fn wheel_horizontal(&self, delta: i32) -> Result<()> {
        self.inner.wheel_horizontal(delta)
    }

    pub fn key(&self, scan_code: u16, extended: bool, down: bool) -> Result<()> {
        self.inner.key(scan_code, extended, down)
    }

    /// Lift every contact this injector is currently holding.
    pub fn release_all(&self) {
        let _ = self.inner.touch_up();
        let _ = self.inner.pen_up();
    }
}

/// Process-wide injector so the synthetic devices stay initialised between
/// packets instead of being created and destroyed per sample.
fn shared_injector<F, T>(use_injector: F) -> Result<T>
where
    F: FnOnce(&PointerInjector) -> Result<T>,
{
    static SHARED: std::sync::Mutex<Option<PointerInjector>> = std::sync::Mutex::new(None);
    let mut guard = SHARED
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    if guard.is_none() {
        *guard = Some(PointerInjector::new()?);
    }
    match guard.as_ref() {
        Some(injector) => use_injector(injector),
        None => Err(ChoshiError::Unsupported("synthetic pointer device")),
    }
}

pub fn inject_pen(sample: &PenSample) -> Result<()> {
    shared_injector(|injector| injector.pen(sample))
}

pub fn lift_pen() -> Result<()> {
    shared_injector(|injector| injector.pen_up())
}

pub fn inject_touch(points: &[TouchSample]) -> Result<()> {
    shared_injector(|injector| injector.touch(points))
}

pub fn lift_touch() -> Result<()> {
    shared_injector(|injector| injector.touch_up())
}

pub fn mouse_delta(dx: i32, dy: i32) -> Result<()> {
    shared_injector(|injector| injector.mouse_delta(dx, dy))
}

pub fn mouse_move_absolute(x: i32, y: i32) -> Result<()> {
    shared_injector(|injector| injector.mouse_move_absolute(x, y))
}

pub fn mouse_button(button: MouseButton, down: bool) -> Result<()> {
    shared_injector(|injector| injector.mouse_button(button, down))
}

pub fn wheel(delta: i32) -> Result<()> {
    shared_injector(|injector| injector.wheel(delta))
}

pub fn wheel_horizontal(delta: i32) -> Result<()> {
    shared_injector(|injector| injector.wheel_horizontal(delta))
}

pub fn key(scan_code: u16, extended: bool, down: bool) -> Result<()> {
    shared_injector(|injector| injector.key(scan_code, extended, down))
}

pub fn release_all() {
    let _ = shared_injector(|injector| {
        injector.release_all();
        Ok(())
    });
}

/// Physical size of the primary display, used to centre prototype tests.
pub fn primary_display_size() -> Option<(i32, i32)> {
    imp::primary_display_size()
}

#[cfg(target_os = "windows")]
mod imp {
    use super::{MouseButton, PenSample, TouchSample};
    use crate::{ChoshiError, Result};
    use std::collections::HashMap;
    use std::mem::{size_of, zeroed};
    use std::sync::Mutex;
    use windows::Win32::Foundation::{POINT, RECT};
    use windows::Win32::UI::Controls::{
        CreateSyntheticPointerDevice, DestroySyntheticPointerDevice, HSYNTHETICPOINTERDEVICE,
        POINTER_FEEDBACK_DEFAULT, POINTER_TYPE_INFO,
    };
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBDINPUT, KEYEVENTF_EXTENDEDKEY,
        KEYEVENTF_KEYUP, KEYEVENTF_SCANCODE, MOUSEEVENTF_ABSOLUTE, MOUSEEVENTF_HWHEEL,
        MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP, MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP,
        MOUSEEVENTF_MOVE,
        MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_VIRTUALDESK, MOUSEEVENTF_WHEEL,
        MOUSEEVENTF_XDOWN, MOUSEEVENTF_XUP, MOUSEINPUT, MOUSE_EVENT_FLAGS, VIRTUAL_KEY,
    };
    use windows::Win32::UI::Input::Pointer::{
        InjectSyntheticPointerInput, POINTER_FLAGS, POINTER_FLAG_DOWN, POINTER_FLAG_INCONTACT,
        POINTER_FLAG_INRANGE, POINTER_FLAG_PRIMARY, POINTER_FLAG_UP, POINTER_FLAG_UPDATE,
        POINTER_INFO,
    };
    use windows::Win32::UI::WindowsAndMessaging::{
        GetSystemMetrics, PEN_FLAG_BARREL, PEN_FLAG_ERASER, PEN_FLAG_INVERTED, PEN_FLAG_NONE,
        PEN_MASK_PRESSURE, PEN_MASK_TILT_X, PEN_MASK_TILT_Y, PT_PEN, PT_TOUCH, SM_CXSCREEN,
        SM_CXVIRTUALSCREEN, SM_CYSCREEN, SM_CYVIRTUALSCREEN, SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN,
        TOUCH_FLAG_NONE, TOUCH_MASK_CONTACTAREA, TOUCH_MASK_PRESSURE, XBUTTON1, XBUTTON2,
    };

    /// Windows pen pressure resolution.
    const WINDOWS_PRESSURE_MAX: u32 = 1024;
    /// Native tablet pressure resolution.
    const TABLET_PRESSURE_MAX: u32 = 4096;
    const MAX_TOUCH_CONTACTS: usize = 10;

    struct PenState {
        in_contact: bool,
        x: f64,
        y: f64,
    }

    pub struct Injector {
        pen_device: HSYNTHETICPOINTERDEVICE,
        touch_device: HSYNTHETICPOINTERDEVICE,
        pen_state: Mutex<PenState>,
        touch_state: Mutex<HashMap<u32, (f64, f64)>>,
    }

    // The synthetic pointer handles are process-wide device handles; the
    // injector serialises every call through the two state mutexes.
    unsafe impl Send for Injector {}
    unsafe impl Sync for Injector {}

    impl Injector {
        pub fn new() -> Result<Self> {
            if !super::is_supported() {
                return Err(ChoshiError::Unsupported("synthetic pointer device"));
            }
            unsafe {
                let pen_device = CreateSyntheticPointerDevice(PT_PEN, 1, POINTER_FEEDBACK_DEFAULT)
                    .map_err(|err| ChoshiError::Win32(format!("pen device: {err}")))?;
                let touch_device = CreateSyntheticPointerDevice(
                    PT_TOUCH,
                    MAX_TOUCH_CONTACTS as u32,
                    POINTER_FEEDBACK_DEFAULT,
                )
                .map_err(|err| {
                    let _ = DestroySyntheticPointerDevice(pen_device);
                    ChoshiError::Win32(format!("touch device: {err}"))
                })?;
                Ok(Self {
                    pen_device,
                    touch_device,
                    pen_state: Mutex::new(PenState {
                        in_contact: false,
                        x: 0.0,
                        y: 0.0,
                    }),
                    touch_state: Mutex::new(HashMap::new()),
                })
            }
        }

        pub fn pen(&self, sample: &PenSample) -> Result<()> {
            let contact = !sample.hover;
            let mut state = self
                .pen_state
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner());

            let flags = if contact && !state.in_contact {
                POINTER_FLAG_DOWN | POINTER_FLAG_INRANGE | POINTER_FLAG_INCONTACT
            } else if !contact && state.in_contact {
                POINTER_FLAG_UP | POINTER_FLAG_INRANGE
            } else if contact {
                POINTER_FLAG_UPDATE | POINTER_FLAG_INRANGE | POINTER_FLAG_INCONTACT
            } else {
                POINTER_FLAG_UPDATE | POINTER_FLAG_INRANGE
            };

            let mut info: POINTER_TYPE_INFO = unsafe { zeroed() };
            info.r#type = PT_PEN;
            let pen = unsafe { &mut info.Anonymous.penInfo };
            fill_pointer_info(&mut pen.pointerInfo, 1, flags, sample.x, sample.y);
            pen.penMask = PEN_MASK_PRESSURE | PEN_MASK_TILT_X | PEN_MASK_TILT_Y;
            pen.pressure = scale_pressure(sample.pressure);
            pen.tiltX = sample.tilt_x.clamp(-90, 90);
            pen.tiltY = sample.tilt_y.clamp(-90, 90);
            pen.penFlags = if sample.barrel {
                PEN_FLAG_BARREL
            } else if sample.eraser {
                PEN_FLAG_ERASER | PEN_FLAG_INVERTED
            } else {
                PEN_FLAG_NONE
            };

            inject(self.pen_device, &info)?;
            state.in_contact = contact;
            state.x = sample.x;
            state.y = sample.y;
            Ok(())
        }

        pub fn pen_up(&self) -> Result<()> {
            let mut state = self
                .pen_state
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            if !state.in_contact {
                return Ok(());
            }
            let mut info: POINTER_TYPE_INFO = unsafe { zeroed() };
            info.r#type = PT_PEN;
            let pen = unsafe { &mut info.Anonymous.penInfo };
            fill_pointer_info(
                &mut pen.pointerInfo,
                1,
                POINTER_FLAG_UP | POINTER_FLAG_INRANGE,
                state.x,
                state.y,
            );
            pen.penMask = PEN_MASK_PRESSURE;
            inject(self.pen_device, &info)?;
            state.in_contact = false;
            Ok(())
        }

        pub fn touch(&self, points: &[TouchSample]) -> Result<()> {
            let mut active = self
                .touch_state
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            if points.is_empty() {
                return self.send_touch_up(&mut active);
            }

            let mut infos: Vec<POINTER_TYPE_INFO> = Vec::with_capacity(MAX_TOUCH_CONTACTS);
            for (slot, sample) in points.iter().take(MAX_TOUCH_CONTACTS).enumerate() {
                let is_new = !active.contains_key(&sample.id);
                let mut flags = if is_new {
                    POINTER_FLAG_DOWN | POINTER_FLAG_INRANGE | POINTER_FLAG_INCONTACT
                } else {
                    POINTER_FLAG_UPDATE | POINTER_FLAG_INRANGE | POINTER_FLAG_INCONTACT
                };
                if slot == 0 {
                    flags |= POINTER_FLAG_PRIMARY;
                }
                infos.push(touch_info(sample, flags));
            }
            for id in active.keys() {
                if !points.iter().take(MAX_TOUCH_CONTACTS).any(|p| p.id == *id) {
                    let (x, y) = active[id];
                    let mut sample = TouchSample::new(*id, x, y);
                    sample.pressure = 0;
                    infos.push(touch_info(&sample, POINTER_FLAG_UP | POINTER_FLAG_INRANGE));
                }
            }

            inject_many(self.touch_device, &infos)?;
            active.clear();
            for sample in points.iter().take(MAX_TOUCH_CONTACTS) {
                active.insert(sample.id, (sample.x, sample.y));
            }
            Ok(())
        }

        pub fn touch_up(&self) -> Result<()> {
            let mut active = self
                .touch_state
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            self.send_touch_up(&mut active)
        }

        fn send_touch_up(&self, active: &mut HashMap<u32, (f64, f64)>) -> Result<()> {
            if active.is_empty() {
                return Ok(());
            }
            let infos: Vec<POINTER_TYPE_INFO> = active
                .iter()
                .map(|(id, (x, y))| {
                    let mut sample = TouchSample::new(*id, *x, *y);
                    sample.pressure = 0;
                    touch_info(&sample, POINTER_FLAG_UP | POINTER_FLAG_INRANGE)
                })
                .collect();
            inject_many(self.touch_device, &infos)?;
            active.clear();
            Ok(())
        }

        pub fn mouse_delta(&self, dx: i32, dy: i32) -> Result<()> {
            send_mouse(dx, dy, 0, MOUSEEVENTF_MOVE)
        }

        pub fn mouse_move_absolute(&self, x: i32, y: i32) -> Result<()> {
            let origin_x = unsafe { GetSystemMetrics(SM_XVIRTUALSCREEN) };
            let origin_y = unsafe { GetSystemMetrics(SM_YVIRTUALSCREEN) };
            let width = unsafe { GetSystemMetrics(SM_CXVIRTUALSCREEN) }.max(2);
            let height = unsafe { GetSystemMetrics(SM_CYVIRTUALSCREEN) }.max(2);
            let norm_x = ((x - origin_x) as f64 * 65_535.0 / (width - 1) as f64).round() as i32;
            let norm_y = ((y - origin_y) as f64 * 65_535.0 / (height - 1) as f64).round() as i32;
            send_mouse(
                norm_x.clamp(0, 65_535),
                norm_y.clamp(0, 65_535),
                0,
                MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK,
            )
        }

        pub fn mouse_button(&self, button: MouseButton, down: bool) -> Result<()> {
            let (flags, data) = match button {
                MouseButton::Left => (
                    if down {
                        MOUSEEVENTF_LEFTDOWN
                    } else {
                        MOUSEEVENTF_LEFTUP
                    },
                    0,
                ),
                MouseButton::Right => (
                    if down {
                        MOUSEEVENTF_RIGHTDOWN
                    } else {
                        MOUSEEVENTF_RIGHTUP
                    },
                    0,
                ),
                MouseButton::Middle => (
                    if down {
                        MOUSEEVENTF_MIDDLEDOWN
                    } else {
                        MOUSEEVENTF_MIDDLEUP
                    },
                    0,
                ),
                MouseButton::Back => (
                    if down {
                        MOUSEEVENTF_XDOWN
                    } else {
                        MOUSEEVENTF_XUP
                    },
                    i32::from(XBUTTON1),
                ),
                MouseButton::Forward => (
                    if down {
                        MOUSEEVENTF_XDOWN
                    } else {
                        MOUSEEVENTF_XUP
                    },
                    i32::from(XBUTTON2),
                ),
            };
            send_mouse(0, 0, data, flags)
        }

        pub fn wheel(&self, delta: i32) -> Result<()> {
            send_mouse(0, 0, delta, MOUSEEVENTF_WHEEL)
        }

        pub fn wheel_horizontal(&self, delta: i32) -> Result<()> {
            send_mouse(0, 0, delta, MOUSEEVENTF_HWHEEL)
        }

        pub fn key(&self, scan_code: u16, extended: bool, down: bool) -> Result<()> {
            let mut flags = KEYEVENTF_SCANCODE;
            if extended {
                flags |= KEYEVENTF_EXTENDEDKEY;
            }
            if !down {
                flags |= KEYEVENTF_KEYUP;
            }
            let mut input: INPUT = unsafe { zeroed() };
            input.r#type = INPUT_KEYBOARD;
            input.Anonymous = INPUT_0 {
                ki: KEYBDINPUT {
                    wVk: VIRTUAL_KEY(0),
                    wScan: scan_code,
                    dwFlags: flags,
                    time: 0,
                    dwExtraInfo: 0,
                },
            };
            send_inputs(&[input])
        }
    }

    impl Drop for Injector {
        fn drop(&mut self) {
            unsafe {
                let _ = DestroySyntheticPointerDevice(self.pen_device);
                let _ = DestroySyntheticPointerDevice(self.touch_device);
            }
        }
    }

    fn fill_pointer_info(info: &mut POINTER_INFO, id: u32, flags: POINTER_FLAGS, x: f64, y: f64) {
        let point = POINT {
            x: x.round().clamp(i32::MIN as f64, i32::MAX as f64) as i32,
            y: y.round().clamp(i32::MIN as f64, i32::MAX as f64) as i32,
        };
        info.pointerType = PT_PEN;
        info.pointerId = id;
        info.pointerFlags = flags;
        info.ptPixelLocation = point;
        info.ptPixelLocationRaw = point;
        info.historyCount = 1;
    }

    fn touch_info(sample: &TouchSample, flags: POINTER_FLAGS) -> POINTER_TYPE_INFO {
        let mut info: POINTER_TYPE_INFO = unsafe { zeroed() };
        info.r#type = PT_TOUCH;
        let touch = unsafe { &mut info.Anonymous.touchInfo };
        fill_pointer_info(&mut touch.pointerInfo, sample.id, flags, sample.x, sample.y);
        touch.pointerInfo.pointerType = PT_TOUCH;
        touch.touchFlags = TOUCH_FLAG_NONE;
        touch.touchMask = TOUCH_MASK_CONTACTAREA | TOUCH_MASK_PRESSURE;
        touch.pressure = scale_pressure(sample.pressure);
        let half_w = (sample.contact_width.max(1.0) / 2.0).round() as i32;
        let half_h = (sample.contact_height.max(1.0) / 2.0).round() as i32;
        let cx = sample.x.round() as i32;
        let cy = sample.y.round() as i32;
        touch.rcContact = RECT {
            left: cx - half_w,
            top: cy - half_h,
            right: cx + half_w,
            bottom: cy + half_h,
        };
        touch.rcContactRaw = touch.rcContact;
        info
    }

    fn scale_pressure(pressure: u16) -> u32 {
        let value = u32::from(pressure).min(TABLET_PRESSURE_MAX);
        value * WINDOWS_PRESSURE_MAX / TABLET_PRESSURE_MAX
    }

    fn inject(device: HSYNTHETICPOINTERDEVICE, info: &POINTER_TYPE_INFO) -> Result<()> {
        unsafe { InjectSyntheticPointerInput(device, &[*info]) }
            .map_err(|err| ChoshiError::Win32(format!("InjectSyntheticPointerInput: {err}")))
    }

    fn inject_many(device: HSYNTHETICPOINTERDEVICE, infos: &[POINTER_TYPE_INFO]) -> Result<()> {
        unsafe { InjectSyntheticPointerInput(device, infos) }
            .map_err(|err| ChoshiError::Win32(format!("InjectSyntheticPointerInput: {err}")))
    }

    fn send_mouse(dx: i32, dy: i32, data: i32, flags: MOUSE_EVENT_FLAGS) -> Result<()> {
        let mut input: INPUT = unsafe { zeroed() };
        input.r#type = INPUT_MOUSE;
        input.Anonymous = INPUT_0 {
            mi: MOUSEINPUT {
                dx,
                dy,
                mouseData: data as u32,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: 0,
            },
        };
        send_inputs(&[input])
    }

    fn send_inputs(inputs: &[INPUT]) -> Result<()> {
        let sent = unsafe { SendInput(inputs, size_of::<INPUT>() as i32) };
        if sent as usize == inputs.len() {
            Ok(())
        } else {
            Err(ChoshiError::Win32(format!(
                "SendInput injected {sent} of {} events",
                inputs.len()
            )))
        }
    }

    pub fn primary_display_size() -> Option<(i32, i32)> {
        let width = unsafe { GetSystemMetrics(SM_CXSCREEN) };
        let height = unsafe { GetSystemMetrics(SM_CYSCREEN) };
        (width > 0 && height > 0).then_some((width, height))
    }
}

#[cfg(not(target_os = "windows"))]
mod imp {
    use super::{MouseButton, PenSample, TouchSample};
    use crate::{ChoshiError, Result};

    pub struct Injector;

    impl Injector {
        pub fn new() -> Result<Self> {
            Err(ChoshiError::Unsupported("synthetic pointer device"))
        }

        pub fn pen(&self, _sample: &PenSample) -> Result<()> {
            Err(ChoshiError::Unsupported("synthetic pen input"))
        }

        pub fn pen_up(&self) -> Result<()> {
            Err(ChoshiError::Unsupported("synthetic pen input"))
        }

        pub fn touch(&self, _points: &[TouchSample]) -> Result<()> {
            Err(ChoshiError::Unsupported("synthetic touch input"))
        }

        pub fn touch_up(&self) -> Result<()> {
            Err(ChoshiError::Unsupported("synthetic touch input"))
        }

        pub fn mouse_delta(&self, _dx: i32, _dy: i32) -> Result<()> {
            Err(ChoshiError::Unsupported("HID passthrough"))
        }

        pub fn mouse_move_absolute(&self, _x: i32, _y: i32) -> Result<()> {
            Err(ChoshiError::Unsupported("HID passthrough"))
        }

        pub fn mouse_button(&self, _button: MouseButton, _down: bool) -> Result<()> {
            Err(ChoshiError::Unsupported("HID passthrough"))
        }

        pub fn wheel(&self, _delta: i32) -> Result<()> {
            Err(ChoshiError::Unsupported("HID passthrough"))
        }

        pub fn wheel_horizontal(&self, _delta: i32) -> Result<()> {
            Err(ChoshiError::Unsupported("HID passthrough"))
        }

        pub fn key(&self, _scan_code: u16, _extended: bool, _down: bool) -> Result<()> {
            Err(ChoshiError::Unsupported("HID passthrough"))
        }
    }

    pub fn primary_display_size() -> Option<(i32, i32)> {
        None
    }
}
