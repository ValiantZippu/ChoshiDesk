//! Turns express input packets into injection actions.
//!
//! The wire format carries one pointer per record, while the Windows touch API
//! injects a whole contact set per frame, so [`InputDispatch`] keeps the active
//! contacts and re-sends the set on every change. Mouse buttons travel as a
//! state mask rather than press/release events; the dispatcher diffs the mask
//! so a lost packet cannot leave a button stuck down.
//!
//! Coordinates are passed through unchanged: the wired second screen runs the
//! virtual display at the tablet's panel size, so tablet pixels are desktop
//! pixels. Packets are clamped by the injector's own display bounds.

use std::collections::{BTreeMap, BTreeSet};

use crate::{
    input_lane::{buttons, flags, ExpressInputPacket, InputKind},
    stylus::{self, MouseButton, PenSample, TouchSample},
    Result,
};

/// One injection step derived from a packet.
#[derive(Debug, Clone, PartialEq)]
pub enum Injection {
    Pen(PenSample),
    PenUp,
    Touch(Vec<TouchSample>),
    TouchUp,
    MouseDelta(i32, i32),
    MouseMove(i32, i32),
    MouseButton(MouseButton, bool),
    Wheel(i32),
    HWheel(i32),
    Key {
        scan_code: u16,
        extended: bool,
        down: bool,
    },
}

#[derive(Debug, Default)]
pub struct InputDispatch {
    contacts: BTreeMap<u8, TouchSample>,
    mouse_buttons: u8,
    keys: BTreeSet<(u16, bool)>,
}

impl InputDispatch {
    pub fn new() -> Self {
        Self::default()
    }

    /// Decodes one packet into the actions it implies. Pure, so the mapping is
    /// testable without a synthetic pointer device.
    pub fn translate(&mut self, packet: &ExpressInputPacket) -> Vec<Injection> {
        match packet.kind {
            InputKind::Pen => self.translate_pen(packet),
            InputKind::Touch => self.translate_touch(packet),
            InputKind::Mouse => self.translate_mouse(packet),
            InputKind::Key => {
                let key = (packet.scan_code, packet.flags & flags::EXTENDED != 0);
                let down = packet.flags & flags::RELEASE == 0;
                if down {
                    self.keys.insert(key);
                } else {
                    self.keys.remove(&key);
                }
                vec![Injection::Key {
                    scan_code: key.0,
                    extended: key.1,
                    down,
                }]
            }
        }
    }

    fn translate_pen(&mut self, packet: &ExpressInputPacket) -> Vec<Injection> {
        if packet.flags & flags::CONTACT_END != 0 {
            return vec![Injection::PenUp];
        }
        vec![Injection::Pen(PenSample {
            x: packet.x as f64,
            y: packet.y as f64,
            pressure: packet.pressure,
            tilt_x: packet.tilt_x as i32,
            tilt_y: packet.tilt_y as i32,
            hover: packet.flags & flags::HOVER != 0,
            barrel: packet.buttons & buttons::BARREL != 0,
            eraser: packet.buttons & buttons::ERASER != 0,
        })]
    }

    fn translate_touch(&mut self, packet: &ExpressInputPacket) -> Vec<Injection> {
        if packet.flags & flags::CONTACT_END != 0 {
            self.contacts.remove(&packet.pointer_id);
            if self.contacts.is_empty() {
                return vec![Injection::TouchUp];
            }
        } else {
            self.contacts.insert(
                packet.pointer_id,
                TouchSample {
                    id: packet.pointer_id as u32,
                    x: packet.x as f64,
                    y: packet.y as f64,
                    pressure: packet.pressure,
                    contact_width: 8.0,
                    contact_height: 8.0,
                },
            );
        }
        let points: Vec<TouchSample> = self.contacts.values().copied().collect();
        vec![Injection::Touch(points)]
    }

    fn translate_mouse(&mut self, packet: &ExpressInputPacket) -> Vec<Injection> {
        let mut actions = Vec::new();
        const BUTTONS: [(u8, MouseButton); 3] = [
            (buttons::LEFT, MouseButton::Left),
            (buttons::RIGHT, MouseButton::Right),
            (buttons::MIDDLE, MouseButton::Middle),
        ];
        // A wheel-only record carries no button state, so diffing its zero
        // mask would release a button held by the previous packet.
        let wheel_only = packet.flags & (flags::WHEEL | flags::HWHEEL) != 0
            && packet.buttons == 0;
        if !wheel_only {
            for (bit, button) in BUTTONS {
                let was_down = self.mouse_buttons & bit != 0;
                let is_down = packet.buttons & bit != 0;
                if is_down && !was_down {
                    actions.push(Injection::MouseButton(button, true));
                } else if !is_down && was_down {
                    actions.push(Injection::MouseButton(button, false));
                }
            }
            self.mouse_buttons = packet.buttons & (buttons::LEFT | buttons::RIGHT | buttons::MIDDLE);
        }
        if packet.flags & flags::ABSOLUTE != 0 {
            actions.push(Injection::MouseMove(packet.x as i32, packet.y as i32));
            return actions;
        }
        let wheels = packet.flags & (flags::WHEEL | flags::HWHEEL);
        if packet.flags & flags::WHEEL != 0 {
            actions.push(Injection::Wheel(packet.delta_y as i32));
        }
        if packet.flags & flags::HWHEEL != 0 {
            actions.push(Injection::HWheel(packet.delta_x as i32));
        }
        if wheels == 0 && (packet.delta_x != 0 || packet.delta_y != 0) {
            actions.push(Injection::MouseDelta(
                packet.delta_x as i32,
                packet.delta_y as i32,
            ));
        }
        actions
    }

    /// Lifts keys the peer was holding when the lane stopped, so an unplug in
    /// the middle of a chord cannot leave Ctrl or Alt down on the desktop.
    pub fn release_keys(&mut self) {
        for (scan_code, extended) in std::mem::take(&mut self.keys) {
            let _ = stylus::key(scan_code, extended, false);
        }
    }

    /// Applies one packet. A failure is returned so the caller can log it once;
    /// the dispatcher state still advances, so it recovers on the next packet.
    pub fn handle(&mut self, packet: &ExpressInputPacket) -> Result<()> {
        for injection in self.translate(packet) {
            self.apply(injection)?;
        }
        Ok(())
    }

    fn apply(&mut self, injection: Injection) -> Result<()> {
        match injection {
            Injection::Pen(sample) => stylus::inject_pen(&sample),
            Injection::PenUp => stylus::lift_pen(),
            Injection::Touch(points) => stylus::inject_touch(&points),
            Injection::TouchUp => stylus::lift_touch(),
            Injection::MouseDelta(dx, dy) => stylus::mouse_delta(dx, dy),
            Injection::MouseMove(x, y) => stylus::mouse_move_absolute(x, y),
            Injection::MouseButton(button, down) => stylus::mouse_button(button, down),
            Injection::Wheel(delta) => stylus::wheel(delta),
            Injection::HWheel(delta) => stylus::wheel_horizontal(delta),
            Injection::Key {
                scan_code,
                extended,
                down,
            } => stylus::key(scan_code, extended, down),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pen_contact_maps_to_a_sample_and_a_lift() {
        let mut dispatch = InputDispatch::new();
        let down = ExpressInputPacket::pen(
            1,
            2560,
            1600,
            4096,
            -12,
            34,
            flags::CONTACT_BEGIN,
            buttons::BARREL,
            10,
        );
        let actions = dispatch.translate(&down);
        let Injection::Pen(sample) = &actions[0] else {
            panic!("pen packet must inject a sample: {actions:?}");
        };
        assert_eq!(sample.pressure, 4096);
        assert_eq!((sample.tilt_x, sample.tilt_y), (-12, 34));
        assert!(sample.barrel);
        assert!(!sample.hover);

        let up = ExpressInputPacket::pen(1, 2560, 1600, 0, 0, 0, flags::CONTACT_END, 0, 11);
        assert_eq!(dispatch.translate(&up), vec![Injection::PenUp]);
    }

    #[test]
    fn touch_contacts_accumulate_and_release_with_the_last_finger() {
        let mut dispatch = InputDispatch::new();
        let first = ExpressInputPacket::touch(0, 100, 200, 1000, flags::CONTACT_BEGIN, 1);
        let actions = dispatch.translate(&first);
        let Injection::Touch(points) = &actions[0] else {
            panic!("touch packet must inject contacts: {actions:?}");
        };
        assert_eq!(points.len(), 1);

        let second = ExpressInputPacket::touch(1, 300, 400, 1000, flags::CONTACT_BEGIN, 2);
        let Injection::Touch(points) = &dispatch.translate(&second)[0] else {
            panic!("second contact must join the set");
        };
        assert_eq!(points.len(), 2);
        assert_eq!(points[1].id, 1);

        let lift_first = ExpressInputPacket::touch(0, 100, 200, 0, flags::CONTACT_END, 3);
        let Injection::Touch(points) = &dispatch.translate(&lift_first)[0] else {
            panic!("one contact must remain");
        };
        assert_eq!(points.len(), 1);
        assert_eq!(points[0].id, 1);

        let lift_last = ExpressInputPacket::touch(1, 300, 400, 0, flags::CONTACT_END, 4);
        assert_eq!(dispatch.translate(&lift_last), vec![Injection::TouchUp]);
    }

    #[test]
    fn mouse_buttons_are_diffed_and_wheel_is_forwarded() {
        let mut dispatch = InputDispatch::new();
        let press = ExpressInputPacket::mouse(0, 0, buttons::LEFT, 0, 1);
        assert_eq!(
            dispatch.translate(&press),
            vec![Injection::MouseButton(MouseButton::Left, true)]
        );
        let drag = ExpressInputPacket::mouse(12, -4, buttons::LEFT, 0, 2);
        assert_eq!(
            dispatch.translate(&drag),
            vec![Injection::MouseDelta(12, -4)],
            "a held button is not re-pressed"
        );
        let release = ExpressInputPacket::mouse(0, 0, 0, flags::RELEASE, 3);
        assert_eq!(
            dispatch.translate(&release),
            vec![Injection::MouseButton(MouseButton::Left, false)]
        );
        let scroll = ExpressInputPacket::mouse(0, -120, 0, flags::WHEEL, 4);
        assert_eq!(dispatch.translate(&scroll), vec![Injection::Wheel(-120)]);
        let hscroll = ExpressInputPacket::mouse(120, 0, 0, flags::HWHEEL, 5);
        assert_eq!(dispatch.translate(&hscroll), vec![Injection::HWheel(120)]);
    }

    #[test]
    fn wheel_does_not_release_a_held_button() {
        let mut dispatch = InputDispatch::new();
        let mut press = ExpressInputPacket::mouse(0, 0, buttons::LEFT, flags::ABSOLUTE, 1);
        press.x = 10;
        press.y = 10;
        dispatch.translate(&press);

        let scroll = ExpressInputPacket::mouse(0, -120, 0, flags::WHEEL, 2);
        assert_eq!(dispatch.translate(&scroll), vec![Injection::Wheel(-120)]);
        assert_eq!(
            dispatch.mouse_buttons & buttons::LEFT,
            buttons::LEFT,
            "the wheel record carries no button state"
        );
    }

    #[test]
    fn absolute_mouse_moves_to_a_position_and_keeps_its_button_state() {
        let mut dispatch = InputDispatch::new();
        let mut press = ExpressInputPacket::mouse(0, 0, buttons::LEFT, flags::ABSOLUTE, 1);
        press.x = 1280;
        press.y = 800;
        assert_eq!(
            dispatch.translate(&press),
            vec![
                Injection::MouseButton(MouseButton::Left, true),
                Injection::MouseMove(1280, 800),
            ]
        );
        let mut drag = ExpressInputPacket::mouse(0, 0, buttons::LEFT, flags::ABSOLUTE, 2);
        drag.x = 1300;
        drag.y = 820;
        assert_eq!(
            dispatch.translate(&drag),
            vec![Injection::MouseMove(1300, 820)],
            "the held button is not re-pressed"
        );
    }

    #[test]
    fn key_scancodes_carry_extended_and_release_bits() {
        let mut dispatch = InputDispatch::new();
        let down = ExpressInputPacket::key(0x1E, 0, 1);
        assert_eq!(
            dispatch.translate(&down),
            vec![Injection::Key {
                scan_code: 0x1E,
                extended: false,
                down: true,
            }]
        );
        let up = ExpressInputPacket::key(0x48, flags::EXTENDED | flags::RELEASE, 2);
        assert_eq!(
            dispatch.translate(&up),
            vec![Injection::Key {
                scan_code: 0x48,
                extended: true,
                down: false,
            }]
        );
    }
}
