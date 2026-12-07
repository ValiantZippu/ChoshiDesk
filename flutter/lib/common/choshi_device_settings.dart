import 'dart:convert';

import 'package:flutter_hbb/models/platform_model.dart';

/// Per-device settings for one Android tablet.
///
/// Every field is persisted so the choice survives a reconnect and applies to
/// that serial only: two tablets can run different picture and input setups.
/// Colour values are shared with the tablet shader (see [ChoshiColorPreset]),
/// so the same numbers describe the same look on both ends.
class ChoshiDeviceSettings {
  ChoshiDeviceSettings({
    this.autoMatch = true,
    this.width = 0,
    this.height = 0,
    this.refreshHz = 60,
    this.extend = true,
    this.rotationLocked = false,
    this.cas = true,
    this.staticCrisp = true,
    this.sharpness = 0.55,
    this.contrast = 1.0,
    this.blackLevel = 0.02,
    this.gamma = 1.0,
    this.saturation = 1.0,
    this.bitrateAuto = true,
    this.bitrateMbps = 40,
    this.lowLatency = true,
    this.inputMode = ChoshiInputMode.penPalm,
    this.pressureCurve = ChoshiPressureCurve.linear,
    this.tilt = true,
    this.hoverCursor = true,
    this.keyboardSource = ChoshiKeyboardSource.tablet,
  });

  factory ChoshiDeviceSettings.fromJson(Map<String, dynamic> json) {
    return ChoshiDeviceSettings(
      autoMatch: json['auto_match'] != false,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      refreshHz: (json['refresh_hz'] as num?)?.toInt() ?? 60,
      extend: json['extend'] != false,
      rotationLocked: json['rotation_locked'] == true,
      cas: json['cas'] != false,
      staticCrisp: json['static_crisp'] != false,
      sharpness: (json['sharpness'] as num?)?.toDouble() ?? 0.55,
      contrast: (json['contrast'] as num?)?.toDouble() ?? 1.0,
      blackLevel: (json['black_level'] as num?)?.toDouble() ?? 0.02,
      gamma: (json['gamma'] as num?)?.toDouble() ?? 1.0,
      saturation: (json['saturation'] as num?)?.toDouble() ?? 1.0,
      bitrateAuto: json['bitrate_auto'] != false,
      bitrateMbps: (json['bitrate_mbps'] as num?)?.toInt() ?? 40,
      lowLatency: json['low_latency'] != false,
      inputMode: ChoshiInputMode.values.firstWhere(
        (mode) => mode.id == json['input_mode'],
        orElse: () => ChoshiInputMode.penPalm,
      ),
      pressureCurve: ChoshiPressureCurve.values.firstWhere(
        (curve) => curve.id == json['pressure_curve'],
        orElse: () => ChoshiPressureCurve.linear,
      ),
      tilt: json['tilt'] != false,
      hoverCursor: json['hover_cursor'] != false,
      keyboardSource: ChoshiKeyboardSource.values.firstWhere(
        (source) => source.id == json['keyboard_source'],
        orElse: () => ChoshiKeyboardSource.tablet,
      ),
    );
  }

  bool autoMatch;
  int width;
  int height;
  int refreshHz;
  bool extend;
  bool rotationLocked;

  bool cas;
  bool staticCrisp;
  double sharpness;
  double contrast;
  double blackLevel;
  double gamma;
  double saturation;

  bool bitrateAuto;
  int bitrateMbps;
  bool lowLatency;

  ChoshiInputMode inputMode;
  ChoshiPressureCurve pressureCurve;
  bool tilt;
  bool hoverCursor;
  ChoshiKeyboardSource keyboardSource;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'auto_match': autoMatch,
        'width': width,
        'height': height,
        'refresh_hz': refreshHz,
        'extend': extend,
        'rotation_locked': rotationLocked,
        'cas': cas,
        'static_crisp': staticCrisp,
        'sharpness': sharpness,
        'contrast': contrast,
        'black_level': blackLevel,
        'gamma': gamma,
        'saturation': saturation,
        'bitrate_auto': bitrateAuto,
        'bitrate_mbps': bitrateMbps,
        'low_latency': lowLatency,
        'input_mode': inputMode.id,
        'pressure_curve': pressureCurve.id,
        'tilt': tilt,
        'hover_cursor': hoverCursor,
        'keyboard_source': keyboardSource.id,
      };

  /// Wire form for `choshiControlSend`; the keys match
  /// `reference/REPORT/03-PROTOCOL.md`. `bitrate_kbps: 0` means automatic.
  Map<String, dynamic> toControlJson() => <String, dynamic>{
        'sharpness': sharpness,
        'contrast': contrast,
        'black': blackLevel,
        'gamma': gamma,
        'saturation': saturation,
        'cas': cas,
        'static_crisp': staticCrisp,
        'bitrate_kbps': bitrateAuto ? 0 : bitrateMbps * 1000,
        'input_mode': inputMode.id,
        'pressure_curve': pressureCurve.id,
        'tilt': tilt,
        'hover_cursor': hoverCursor,
      };

  void applyPreset(ChoshiColorPreset preset) {
    sharpness = preset.sharpness;
    contrast = preset.contrast;
    blackLevel = preset.blackLevel;
    gamma = preset.gamma;
    saturation = preset.saturation;
  }

  static const String _storageKey = 'choshi-device-settings';

  static String _idFor(String serial) =>
      serial.trim().isEmpty ? 'default' : serial.trim();

  /// Reads the stored settings for [serial], falling back to the defaults.
  static Future<ChoshiDeviceSettings> load(String serial) async {
    final stored = bind.mainGetLocalOption(key: _storageKey);
    if (stored.isEmpty) return ChoshiDeviceSettings();
    try {
      final decoded = jsonDecode(stored);
      if (decoded is! Map) return ChoshiDeviceSettings();
      final entry = decoded[_idFor(serial)];
      if (entry is! Map) return ChoshiDeviceSettings();
      return ChoshiDeviceSettings.fromJson(Map<String, dynamic>.from(entry));
    } catch (_) {
      return ChoshiDeviceSettings();
    }
  }

  /// Persists these settings under [serial], leaving other devices untouched.
  Future<void> save(String serial) async {
    Map<String, dynamic> stored = <String, dynamic>{};
    final raw = bind.mainGetLocalOption(key: _storageKey);
    if (raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          stored = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {
        stored = <String, dynamic>{};
      }
    }
    stored[_idFor(serial)] = toJson();
    await bind.mainSetLocalOption(
      key: _storageKey,
      value: jsonEncode(stored),
    );
  }
}

enum ChoshiInputMode { penPalm, penOnly, multiTouch }

extension ChoshiInputModeInfo on ChoshiInputMode {
  String get id {
    switch (this) {
      case ChoshiInputMode.penPalm:
        return 'pen_palm';
      case ChoshiInputMode.penOnly:
        return 'pen_only';
      case ChoshiInputMode.multiTouch:
        return 'multi_touch';
    }
  }

  String get label {
    switch (this) {
      case ChoshiInputMode.penPalm:
        return 'Pen + palm rejection';
      case ChoshiInputMode.penOnly:
        return 'Pen only';
      case ChoshiInputMode.multiTouch:
        return 'Multi-touch';
    }
  }

  String get shortLabel {
    switch (this) {
      case ChoshiInputMode.penPalm:
        return 'Pen + palm';
      case ChoshiInputMode.penOnly:
        return 'Pen';
      case ChoshiInputMode.multiTouch:
        return 'Touch';
    }
  }
}

enum ChoshiPressureCurve { soft, linear, firm }

extension ChoshiPressureCurveInfo on ChoshiPressureCurve {
  String get id {
    switch (this) {
      case ChoshiPressureCurve.soft:
        return 'soft';
      case ChoshiPressureCurve.linear:
        return 'linear';
      case ChoshiPressureCurve.firm:
        return 'firm';
    }
  }

  String get label {
    switch (this) {
      case ChoshiPressureCurve.soft:
        return 'Soft';
      case ChoshiPressureCurve.linear:
        return 'Linear';
      case ChoshiPressureCurve.firm:
        return 'Firm';
    }
  }
}

enum ChoshiKeyboardSource { tablet, hub }

extension ChoshiKeyboardSourceInfo on ChoshiKeyboardSource {
  String get id {
    switch (this) {
      case ChoshiKeyboardSource.tablet:
        return 'tablet';
      case ChoshiKeyboardSource.hub:
        return 'hub';
    }
  }

  String get label {
    switch (this) {
      case ChoshiKeyboardSource.tablet:
        return 'On-screen keyboard';
      case ChoshiKeyboardSource.hub:
        return 'Hub keyboard and mouse';
    }
  }

  String get shortLabel {
    switch (this) {
      case ChoshiKeyboardSource.tablet:
        return 'Tablet';
      case ChoshiKeyboardSource.hub:
        return 'Hub';
    }
  }
}

/// A named colour setup. The values match the ranges the GLES shader accepts.
class ChoshiColorPreset {
  const ChoshiColorPreset({
    required this.id,
    required this.label,
    required this.detail,
    required this.sharpness,
    required this.contrast,
    required this.blackLevel,
    required this.gamma,
    required this.saturation,
  });

  final String id;
  final String label;
  final String detail;
  final double sharpness;
  final double contrast;
  final double blackLevel;
  final double gamma;
  final double saturation;
}

const List<ChoshiColorPreset> kChoshiColorPresets = [
  ChoshiColorPreset(
    id: 'standard',
    label: 'Standard',
    detail: 'Balanced for everyday work',
    sharpness: 0.55,
    contrast: 1.0,
    blackLevel: 0.02,
    gamma: 1.0,
    saturation: 1.0,
  ),
  ChoshiColorPreset(
    id: 'oled',
    label: 'OLED pure black',
    detail: 'Deep blacks, slightly cool',
    sharpness: 0.62,
    contrast: 1.12,
    blackLevel: 0.0,
    gamma: 1.05,
    saturation: 1.05,
  ),
  ChoshiColorPreset(
    id: 'paper',
    label: 'Paper',
    detail: 'Soft contrast for reading',
    sharpness: 0.4,
    contrast: 0.92,
    blackLevel: 0.06,
    gamma: 0.95,
    saturation: 0.85,
  ),
  ChoshiColorPreset(
    id: 'vivid',
    label: 'Vivid art',
    detail: 'Sharp edges, saturated colour',
    sharpness: 0.78,
    contrast: 1.1,
    blackLevel: 0.01,
    gamma: 1.0,
    saturation: 1.25,
  ),
];
