import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../common.dart';
import '../common/choshi_device_settings.dart';
import 'platform_model.dart';

/// Tablet-side writer for the express input lane.
///
/// The lane is a dedicated `TCP_NODELAY` socket (`adb forward tcp:7002`) that
/// carries 20-byte pointer records, so input never queues behind a video
/// keyframe. The lane only runs on the Android client; the desktop consumes
/// the records and injects Windows Ink / multi-touch / HID events.
///
/// Pointer coordinates are desktop pixels: the wired second screen runs the
/// virtual display at the tablet's panel size, so the remote position that
/// [InputModel] already computes is the value Windows expects. Mouse records
/// carry the absolute flag and the same position, because a hub mouse on the
/// tablet has no acceleration curve to reproduce.
class ChoshiExpressInput {
  ChoshiExpressInput._();

  static const int _kindPen = 0;
  static const int _kindTouch = 1;
  static const int _kindMouse = 2;
  static const int _kindKey = 3;

  static const int _flagHover = 1 << 0;
  static const int _flagContactBegin = 1 << 1;
  static const int _flagContactEnd = 1 << 2;
  static const int _flagRelease = 1 << 3;
  static const int _flagExtended = 1 << 4;
  static const int _flagWheel = 1 << 5;
  static const int _flagHWheel = 1 << 6;
  static const int _flagAbsolute = 1 << 7;

  static const int _buttonLeft = 1 << 0;
  static const int _buttonRight = 1 << 1;
  static const int _buttonMiddle = 1 << 2;
  static const int _buttonBarrel = 1 << 3;
  static const int _buttonEraser = 1 << 4;

  static const int _pressureMax = 4096;
  static const Duration _pollInterval = Duration(milliseconds: 500);

  static bool _connected = false;
  static Timer? _poller;
  static const MethodChannel _controlChannel = MethodChannel('choshi/video');
  static const int _modePenOnly = 1;
  static int _inputMode = 0;
  static double _pressureExponent = 1.0;
  static bool _tiltEnabled = true;
  static bool _hoverCursor = true;
  static String? _lastControlRaw;

  /// Whether the desktop currently holds the express connection.
  static bool get active => _connected;

  static ChoshiInputMode get inputMode => switch (_inputMode) {
        1 => ChoshiInputMode.penOnly,
        2 => ChoshiInputMode.multiTouch,
        _ => ChoshiInputMode.penPalm,
      };

  static ChoshiPressureCurve get pressureCurve => _pressureExponent == 1.35
      ? ChoshiPressureCurve.soft
      : _pressureExponent == 0.7
          ? ChoshiPressureCurve.firm
          : ChoshiPressureCurve.linear;

  static bool get tiltEnabled => _tiltEnabled;

  static bool get hoverCursorEnabled => _hoverCursor;

  /// Starts polling the lane state on the tablet. No-op on other hosts and
  /// safe to call more than once.
  static void startPolling() {
    if (kIsWeb || !isAndroid || _poller != null) return;
    unawaited(_refresh());
    _poller = Timer.periodic(_pollInterval, (_) => unawaited(_refresh()));
  }

  /// Forces the next send to skip the lane, e.g. when a session closes.
  static void markDisconnected() => _connected = false;

  static Future<void> _refresh() async {
    try {
      final status = jsonDecode(bind.choshiTabletStatus()) as Map;
      _connected = status['state'] == 'connected';
    } catch (e) {
      // A failed poll must not leave stale input routed to a dead socket.
      _connected = false;
      debugPrint('choshi tablet status poll failed: $e');
    }
    await _refreshControl();
  }

  /// Applies the input half of the desktop's control block: `pen_only` stops
  /// touch records, and the pressure curve shapes every pen sample. The block
  /// is only applied when it changes, so a choice made on the tablet is not
  /// undone by the next poll of an unchanged block.
  static Future<void> _refreshControl() async {
    try {
      final raw = await _controlChannel.invokeMethod<String>('controlSettings');
      if (raw == null || raw == '{}' || raw == _lastControlRaw) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      _lastControlRaw = raw;
      _applyFields(
        inputMode: decoded['input_mode'] is String
            ? decoded['input_mode'] as String
            : null,
        pressureCurve: decoded['pressure_curve'] is String
            ? decoded['pressure_curve'] as String
            : null,
        tilt: decoded['tilt'] != false,
        hoverCursor: decoded['hover_cursor'] != false,
      );
    } on MissingPluginException {
      // Desktop hosts have no shader channel; keep the defaults.
    } on PlatformException catch (e) {
      debugPrint('choshi control settings poll failed: ${e.message}');
    }
  }

  /// Applies the tablet's own input settings. The desktop's block still wins
  /// when the user changes it, because that produces a new payload.
  static void applyLocalSettings(ChoshiDeviceSettings settings) {
    _applyFields(
      inputMode: settings.inputMode.id,
      pressureCurve: settings.pressureCurve.id,
      tilt: settings.tilt,
      hoverCursor: settings.hoverCursor,
    );
  }

  static void _applyFields({
    required String? inputMode,
    required String? pressureCurve,
    required bool tilt,
    required bool hoverCursor,
  }) {
    _inputMode = switch (inputMode) {
      'pen_only' => _modePenOnly,
      'multi_touch' => 2,
      _ => 0,
    };
    _pressureExponent = switch (pressureCurve) {
      'soft' => 0.7,
      'firm' => 1.35,
      _ => 1.0,
    };
    _tiltEnabled = tilt;
    _hoverCursor = hoverCursor;
  }

  /// Forwards an absolute mouse position with the current button mask.
  static bool mouse({
    required double x,
    required double y,
    required int flutterButtons,
    bool down = false,
    bool up = false,
  }) {
    if (!_connected) return false;
    var flags = _flagAbsolute;
    if (down) flags |= _flagContactBegin;
    if (up) flags |= _flagContactEnd;
    return _send(
      kind: _kindMouse,
      flags: flags,
      buttons: _buttons(flutterButtons),
      x: x,
      y: y,
    );
  }

  /// Forwards one stylus sample. [pressure] is Flutter's 0..1 pressure,
  /// [tiltX]/[tiltY] are radians, [hover] is a pen in range but not touching.
  static bool pen({
    required double x,
    required double y,
    required double pressure,
    required double tiltX,
    required double tiltY,
    required int flutterButtons,
    bool down = false,
    bool up = false,
    bool hover = false,
    bool inverted = false,
  }) {
    if (!_connected) return false;
    if (hover && !_hoverCursor) return false;
    var flags = 0;
    if (hover) flags |= _flagHover;
    if (down) flags |= _flagContactBegin;
    if (up) flags |= _flagContactEnd;
    var buttons = _buttons(flutterButtons);
    if (inverted) buttons |= _buttonEraser;
    return _send(
      kind: _kindPen,
      flags: flags,
      buttons: buttons,
      x: x,
      y: y,
      pressure:
          (math.pow(pressure.clamp(0.0, 1.0), _pressureExponent) * _pressureMax)
              .round(),
      tiltX: _tiltEnabled ? tiltX : 0,
      tiltY: _tiltEnabled ? tiltY : 0,
    );
  }

  /// Forwards one contact of a multi-touch frame.
  static bool touch({
    required int pointerId,
    required double x,
    required double y,
    required double pressure,
    bool down = false,
    bool up = false,
  }) {
    if (!_connected || _inputMode == _modePenOnly) return false;
    var flags = 0;
    if (down) flags |= _flagContactBegin;
    if (up) flags |= _flagContactEnd;
    return _send(
      kind: _kindTouch,
      flags: flags,
      pointerId: pointerId,
      x: x,
      y: y,
      pressure: (pressure.clamp(0.0, 1.0) * _pressureMax).round(),
    );
  }

  /// Forwards a wheel notch. Positive [dy] scrolls the desktop up, matching the
  /// existing control-channel convention; [dx] is a horizontal wheel notch.
  static bool wheel({required double dx, required double dy}) {
    if (!_connected) return false;
    if (dx.abs() >= dy.abs()) {
      if (dx == 0) return false;
      return _send(
        kind: _kindMouse,
        flags: _flagHWheel,
        deltaX: dx > 0 ? -120 : 120,
      );
    }
    return _send(
      kind: _kindMouse,
      flags: _flagWheel,
      deltaY: dy > 0 ? -120 : 120,
    );
  }

  static int _buttons(int flutterButtons) {
    var buttons = 0;
    if (flutterButtons & kPrimaryButton != 0) buttons |= _buttonLeft;
    if (flutterButtons & kSecondaryButton != 0) {
      buttons |= _buttonRight | _buttonBarrel;
    }
    if (flutterButtons & kMiddleMouseButton != 0) buttons |= _buttonMiddle;
    return buttons;
  }

  /// USB HID Keyboard/Keypad usage → Windows Set 1 scan code. A hub keyboard
  /// reports the same usage on every Android OEM, while the platform key code
  /// does not, so the physical path is mapped from HID directly.
  static const Map<int, int> _scancodes = {
    0x04: 0x1E, // A
    0x05: 0x30, // B
    0x06: 0x2E, // C
    0x07: 0x20, // D
    0x08: 0x12, // E
    0x09: 0x21, // F
    0x0A: 0x22, // G
    0x0B: 0x23, // H
    0x0C: 0x17, // I
    0x0D: 0x24, // J
    0x0E: 0x25, // K
    0x0F: 0x26, // L
    0x10: 0x32, // M
    0x11: 0x31, // N
    0x12: 0x18, // O
    0x13: 0x19, // P
    0x14: 0x10, // Q
    0x15: 0x13, // R
    0x16: 0x1F, // S
    0x17: 0x14, // T
    0x18: 0x16, // U
    0x19: 0x2F, // V
    0x1A: 0x11, // W
    0x1B: 0x2D, // X
    0x1C: 0x15, // Y
    0x1D: 0x2C, // Z
    0x1E: 0x02, // 1
    0x1F: 0x03, // 2
    0x20: 0x04, // 3
    0x21: 0x05, // 4
    0x22: 0x06, // 5
    0x23: 0x07, // 6
    0x24: 0x08, // 7
    0x25: 0x09, // 8
    0x26: 0x0A, // 9
    0x27: 0x0B, // 0
    0x28: 0x1C, // Enter
    0x29: 0x01, // Escape
    0x2A: 0x0E, // Backspace
    0x2B: 0x0F, // Tab
    0x2C: 0x39, // Space
    0x2D: 0x0C, // -
    0x2E: 0x0D, // =
    0x2F: 0x1A, // [
    0x30: 0x1B, // ]
    0x31: 0x2B, // backslash
    0x32: 0x2B, // non-US #
    0x33: 0x27, // ;
    0x34: 0x28, // '
    0x35: 0x29, // `
    0x36: 0x33, // ,
    0x37: 0x34, // .
    0x38: 0x35, // /
    0x39: 0x3A, // Caps Lock
    0x3A: 0x3B, // F1
    0x3B: 0x3C, // F2
    0x3C: 0x3D, // F3
    0x3D: 0x3E, // F4
    0x3E: 0x3F, // F5
    0x3F: 0x40, // F6
    0x40: 0x41, // F7
    0x41: 0x42, // F8
    0x42: 0x43, // F9
    0x43: 0x44, // F10
    0x44: 0x57, // F11
    0x45: 0x58, // F12
    0x47: 0x46, // Scroll Lock
    0x49: 0x52, // Insert
    0x4A: 0x47, // Home
    0x4B: 0x49, // Page Up
    0x4C: 0x53, // Delete
    0x4D: 0x4F, // End
    0x4E: 0x51, // Page Down
    0x4F: 0x4D, // Right
    0x50: 0x4B, // Left
    0x51: 0x50, // Down
    0x52: 0x48, // Up
    0x53: 0x45, // Num Lock
    0x54: 0x35, // Keypad /
    0x55: 0x37, // Keypad *
    0x56: 0x4A, // Keypad -
    0x57: 0x4E, // Keypad +
    0x58: 0x1C, // Keypad Enter
    0x59: 0x4F, // Keypad 1
    0x5A: 0x50, // Keypad 2
    0x5B: 0x51, // Keypad 3
    0x5C: 0x4B, // Keypad 4
    0x5D: 0x4C, // Keypad 5
    0x5E: 0x4D, // Keypad 6
    0x5F: 0x47, // Keypad 7
    0x60: 0x48, // Keypad 8
    0x61: 0x49, // Keypad 9
    0x62: 0x52, // Keypad 0
    0x63: 0x53, // Keypad .
    0x64: 0x56, // non-US backslash
    0x65: 0x5D, // Application
    0x67: 0x59, // Keypad =
    0x68: 0x64, // F13
    0x69: 0x65, // F14
    0x6A: 0x66, // F15
    0x6B: 0x67, // F16
    0x6C: 0x68, // F17
    0x6D: 0x69, // F18
    0x6E: 0x6A, // F19
    0x6F: 0x6B, // F20
    0x70: 0x6C, // F21
    0x71: 0x6D, // F22
    0x72: 0x6E, // F23
    0x73: 0x76, // F24
    0xE0: 0x1D, // Left Ctrl
    0xE1: 0x2A, // Left Shift
    0xE2: 0x38, // Left Alt
    0xE3: 0x5B, // Left GUI
    0xE4: 0x1D, // Right Ctrl
    0xE5: 0x36, // Right Shift
    0xE6: 0x38, // Right Alt
    0xE7: 0x5C, // Right GUI
  };

  /// Usages that Windows expects with the `E0` prefix. Pause (`E1`) and Print
  /// Screen (`E0 2A E0 37`) need multi-event sequences, so they stay on the
  /// control channel rather than risk injecting a different key.
  static const Set<int> _extended = {
    0x49, 0x4A, 0x4B, 0x4C, 0x4D, 0x4E, 0x4F, 0x50, 0x51, 0x52, // navigation
    0x54, // Keypad /
    0x58, // Keypad Enter
    0x65, // Application
    0xE3, 0xE4, 0xE6, 0xE7, // GUI and right-hand modifiers
  };

  /// Whether a physical key can travel on the express lane. Media and vendor
  /// keys fall back to the existing control channel.
  static bool handlesKey(int usbHidUsage) =>
      (usbHidUsage >> 16) == 0x0007 &&
      _scancodes.containsKey(usbHidUsage & 0xFFFF);

  /// Forwards one press or release of a physical USB-hub keyboard. Returns
  /// `false` when the key is not a standard keyboard usage, so the caller can
  /// leave it to the legacy path.
  static bool key({required int usbHidUsage, required bool down}) {
    if (!_connected || !handlesKey(usbHidUsage)) return false;
    final usage = usbHidUsage & 0xFFFF;
    var flags = _extended.contains(usage) ? _flagExtended : 0;
    if (!down) flags |= _flagRelease;
    return _send(kind: _kindKey, flags: flags, scanCode: _scancodes[usage]!);
  }

  static int _u16(num value) => value.round().clamp(0, 0xFFFF).toInt();

  static int _i16(num value) => value.round().clamp(-0x8000, 0x7FFF).toInt();

  static int _i8(num value) => value.round().clamp(-0x80, 0x7F).toInt();

  static bool _send({
    required int kind,
    required int flags,
    int pointerId = 0,
    int buttons = 0,
    double x = 0,
    double y = 0,
    int pressure = 0,
    double tiltX = 0,
    double tiltY = 0,
    int deltaX = 0,
    int deltaY = 0,
    int scanCode = 0,
  }) {
    final timestamp = DateTime.now().millisecondsSinceEpoch & 0xFFFF;
    try {
      return bind.choshiInputSend(
        kind: kind,
        flags: flags,
        pointerId: pointerId & 0xFF,
        buttons: buttons & 0xFF,
        x: _u16(x),
        y: _u16(y),
        pressure: pressure.clamp(0, _pressureMax).toInt(),
        tiltX: _i8(tiltX * 180.0 / 3.141592653589793),
        tiltY: _i8(tiltY * 180.0 / 3.141592653589793),
        deltaX: _i16(deltaX),
        deltaY: _i16(deltaY),
        scanCode: scanCode & 0xFFFF,
        timestampMs: timestamp,
      );
    } catch (e) {
      debugPrint('choshi express input send failed: $e');
      return false;
    }
  }
}
