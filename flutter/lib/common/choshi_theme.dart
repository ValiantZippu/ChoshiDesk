import 'package:flutter/material.dart';

/// The four monochrome Choshi palettes, mirrored from `website/assets/styles/
/// themes.css`. The app has one identity and no accent hue: OLED black, gray,
/// light and sepia differ only in ink and paper.
enum ChoshiThemeMode { oled, gray, light, sepia }

extension ChoshiThemeModeInfo on ChoshiThemeMode {
  bool get isDark =>
      this == ChoshiThemeMode.oled || this == ChoshiThemeMode.gray;

  /// Value stored under the `theme` option, matching the website's
  /// `data-base-mode`.
  String get id => name;

  /// User-facing name, mirroring `config/themes.json` `displayName`.
  String get label {
    switch (this) {
      case ChoshiThemeMode.oled:
        return 'Black';
      case ChoshiThemeMode.gray:
        return 'Gray';
      case ChoshiThemeMode.light:
        return 'Light';
      case ChoshiThemeMode.sepia:
        return 'Sepia';
    }
  }
}

/// Resolves the stored `theme` option. The upstream `system` value (and any
/// value written by a future build) resolves from the platform brightness
/// without being rewritten, so a legacy "follow system" install keeps its
/// intent until the user picks one of the four modes.
ChoshiThemeMode choshiModeFromStored(String stored, Brightness brightness) {
  return choshiModeFromId(stored) ??
      (brightness == Brightness.dark
          ? ChoshiThemeMode.oled
          : ChoshiThemeMode.light);
}

/// Maps a stored/theme-event value to a mode, or null when the value belongs
/// to the legacy `system` handling.
ChoshiThemeMode? choshiModeFromId(String id) {
  switch (id) {
    case 'light':
      return ChoshiThemeMode.light;
    case 'sepia':
      return ChoshiThemeMode.sepia;
    case 'gray':
      return ChoshiThemeMode.gray;
    case 'dark':
    case 'oled':
      return ChoshiThemeMode.oled;
    default:
      return null;
  }
}

@immutable
class ChoshiPalette extends ThemeExtension<ChoshiPalette> {
  const ChoshiPalette({
    required this.mode,
    required this.bg,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceInteractive,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.textFaint,
    required this.accent,
    required this.onAccent,
  });

  final ChoshiThemeMode mode;
  final Color bg;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceInteractive;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color textFaint;
  final Color accent;
  final Color onAccent;

  static const oled = ChoshiPalette(
    mode: ChoshiThemeMode.oled,
    bg: Color(0xFF000000),
    surface: Color(0xFF0A0A0A),
    surfaceElevated: Color(0xFF101010),
    surfaceInteractive: Color(0xFF1A1A1A),
    border: Color(0xFF262626),
    textPrimary: Color(0xFFF2F2F2),
    textSecondary: Color(0xFFA0A0A0),
    textMuted: Color(0xFF6E6E6E),
    textFaint: Color(0xFF4A4A4A),
    accent: Color(0xFFE0E0E0),
    onAccent: Color(0xFF121212),
  );

  static const gray = ChoshiPalette(
    mode: ChoshiThemeMode.gray,
    bg: Color(0xFF141414),
    surface: Color(0xFF1E1E1E),
    surfaceElevated: Color(0xFF242424),
    surfaceInteractive: Color(0xFF2A2A2A),
    border: Color(0xFF333333),
    textPrimary: Color(0xFFF0F0F0),
    textSecondary: Color(0xFFB4B4B4),
    textMuted: Color(0xFF868686),
    textFaint: Color(0xFF606060),
    accent: Color(0xFFF0F0F0),
    onAccent: Color(0xFF141414),
  );

  static const light = ChoshiPalette(
    mode: ChoshiThemeMode.light,
    bg: Color(0xFFF5F5F5),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFFFFFFF),
    surfaceInteractive: Color(0xFFFAFAFA),
    border: Color(0xFFDCDCDC),
    textPrimary: Color(0xFF1A1A1A),
    textSecondary: Color(0xFF5E5E5E),
    textMuted: Color(0xFF8E8E8E),
    textFaint: Color(0xFFB4B4B4),
    accent: Color(0xFF3F3F3F),
    onAccent: Color(0xFFF5F5F5),
  );

  static const sepia = ChoshiPalette(
    mode: ChoshiThemeMode.sepia,
    bg: Color(0xFFF4ECD8),
    surface: Color(0xFFE9DEC4),
    surfaceElevated: Color(0xFFE1D5BD),
    surfaceInteractive: Color(0xFFF7F1E6),
    border: Color(0xFFCDBE9F),
    textPrimary: Color(0xFF2C241B),
    textSecondary: Color(0xFF6B5B45),
    textMuted: Color(0xFF96866C),
    textFaint: Color(0xFFB4A78F),
    accent: Color(0xFF3A2E20),
    onAccent: Color(0xFFF4ECD8),
  );

  static const all = [oled, gray, light, sepia];

  static ChoshiPalette forMode(ChoshiThemeMode mode) {
    switch (mode) {
      case ChoshiThemeMode.oled:
        return oled;
      case ChoshiThemeMode.gray:
        return gray;
      case ChoshiThemeMode.light:
        return light;
      case ChoshiThemeMode.sepia:
        return sepia;
    }
  }

  /// The screen's palette, falling back to the signature OLED mode while a
  /// widget is mounted outside a themed subtree (dialogs, overlays).
  static ChoshiPalette of(BuildContext context) =>
      Theme.of(context).extension<ChoshiPalette>() ?? oled;

  @override
  ChoshiPalette copyWith({
    ChoshiThemeMode? mode,
    Color? bg,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceInteractive,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? textFaint,
    Color? accent,
    Color? onAccent,
  }) {
    return ChoshiPalette(
      mode: mode ?? this.mode,
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceInteractive: surfaceInteractive ?? this.surfaceInteractive,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      textFaint: textFaint ?? this.textFaint,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
    );
  }

  @override
  ChoshiPalette lerp(ThemeExtension<ChoshiPalette>? other, double t) {
    if (other is! ChoshiPalette) return this;
    return ChoshiPalette(
      mode: t < 0.5 ? mode : other.mode,
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceInteractive:
          Color.lerp(surfaceInteractive, other.surfaceInteractive, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textFaint: Color.lerp(textFaint, other.textFaint, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
    );
  }
}

/// One UI face across Windows and Android. The display face was removed from
/// the v0.2 shell: headings, labels and prose all use the platform sans, while
/// telemetry and numbers use the system mono face.
class ChoshiFonts {
  ChoshiFonts._();

  static const ui = 'Segoe UI';
  static const display = 'Segoe UI';
  static const mono = 'Consolas';
  static const fallback = <String>[
    'Inter',
    'Roboto',
    'Helvetica Neue',
    'Arial',
  ];
  static const monoFallback = <String>[
    'Cascadia Mono',
    'JetBrains Mono',
    'Roboto Mono',
    'monospace',
  ];
}
