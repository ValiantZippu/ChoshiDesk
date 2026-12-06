/// Live device claims from the Rust session registry.
///
/// `choshi_sessions` returns one entry per ADB serial with the slot and port
/// pair the registry reserved for it, plus the panel the tablet reported on the
/// express lane.
class ChoshiDeviceSession {
  const ChoshiDeviceSession({
    required this.serial,
    required this.slot,
    required this.videoPort,
    required this.inputPort,
    this.panel,
  });

  factory ChoshiDeviceSession.fromJson(Map<String, dynamic> json) {
    final rawPanel = json['panel'];
    return ChoshiDeviceSession(
      serial: json['serial']?.toString() ?? '',
      slot: (json['slot'] as num?)?.toInt() ?? 0,
      videoPort: (json['video_port'] as num?)?.toInt() ?? 0,
      inputPort: (json['input_port'] as num?)?.toInt() ?? 0,
      panel: rawPanel is Map
          ? ChoshiPanelMetrics.fromJson(
              Map<String, dynamic>.from(rawPanel),
            )
          : null,
    );
  }

  final String serial;
  final int slot;
  final int videoPort;
  final int inputPort;
  final ChoshiPanelMetrics? panel;

  String get title => serial.isEmpty ? 'Android tablet' : serial;

  String get slotLabel => 'Slot ${slot + 1}';

  String get detail {
    final metrics = panel;
    if (metrics == null) return '$slotLabel · panel pending';
    return '$slotLabel · ${metrics.label}';
  }

  String get portLabel => 'tcp:$videoPort / tcp:$inputPort';
}

/// Panel metrics reported by the Android client at link start and on rotation
/// or fold changes. [label] is the mode after applying [rotation].
class ChoshiPanelMetrics {
  const ChoshiPanelMetrics({
    required this.widthPx,
    required this.heightPx,
    required this.densityDpi,
    required this.rotation,
    required this.isFoldable,
    this.foldState,
  });

  factory ChoshiPanelMetrics.fromJson(Map<String, dynamic> json) {
    return ChoshiPanelMetrics(
      widthPx: (json['width_px'] as num?)?.toInt() ?? 0,
      heightPx: (json['height_px'] as num?)?.toInt() ?? 0,
      densityDpi: (json['density_dpi'] as num?)?.toInt() ?? 0,
      rotation: (json['rotation'] as num?)?.toInt() ?? 0,
      isFoldable: json['is_foldable'] == true,
      foldState: json['fold_state']?.toString(),
    );
  }

  final int widthPx;
  final int heightPx;
  final int densityDpi;
  final int rotation;
  final bool isFoldable;
  final String? foldState;

  int get modeWidth => rotation == 90 || rotation == 270 ? heightPx : widthPx;

  int get modeHeight => rotation == 90 || rotation == 270 ? widthPx : heightPx;

  String get label => '$modeWidth×$modeHeight';

  String get orientation => modeHeight > modeWidth ? 'Portrait' : 'Landscape';
}
