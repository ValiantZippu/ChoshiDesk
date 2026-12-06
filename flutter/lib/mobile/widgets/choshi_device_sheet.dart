import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/choshi_device_settings.dart';
import 'package:flutter_hbb/common/choshi_theme.dart';

/// Picture, display and input controls for the tablet, as a bottom sheet.
///
/// The five colour sliders drive [ChoshiShaderModel] directly, so a change is
/// visible in the live picture. The remaining choices are stored per device and
/// are the same values the desktop control panel shows.
Future<void> showChoshiDeviceSheet(
  BuildContext context, {
  String serial = 'tablet',
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => ChoshiDeviceSheet(serial: serial),
  );
}

class ChoshiDeviceSheet extends StatefulWidget {
  const ChoshiDeviceSheet({Key? key, this.serial = 'tablet'}) : super(key: key);

  final String serial;

  @override
  State<ChoshiDeviceSheet> createState() => _ChoshiDeviceSheetState();
}

class _ChoshiDeviceSheetState extends State<ChoshiDeviceSheet> {
  ChoshiDeviceSettings? _settings;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final loaded = await ChoshiDeviceSettings.load(widget.serial);
    if (!mounted) return;
    final model = gFFI.choshiShaderModel;
    loaded.sharpness = model.sharpness;
    loaded.contrast = model.contrast;
    loaded.blackLevel = model.blackLevel;
    loaded.gamma = model.gamma;
    loaded.saturation = model.saturation;
    setState(() => _settings = loaded);
  }

  void _update(void Function(ChoshiDeviceSettings settings) change) {
    final settings = _settings;
    if (settings == null) return;
    setState(() => change(settings));
  }

  void _persist() {
    final settings = _settings;
    if (settings == null) return;
    unawaited(settings.save(widget.serial));
  }

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    final settings = _settings;
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.86,
      ),
      decoration: BoxDecoration(
        color: palette.bg,
        border: Border(top: BorderSide(color: palette.border)),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      ),
      child: SafeArea(
        top: false,
        child: settings == null
            ? const SizedBox(
                height: 160,
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 34,
                    height: 3,
                    decoration: BoxDecoration(
                      color: palette.border,
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 10, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Tablet controls',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: palette.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Picture, screen and input for this device',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: palette.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close,
                              size: 18, color: palette.textMuted),
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
                      shrinkWrap: true,
                      children: [
                        _buildPicture(palette, settings),
                        const SizedBox(height: 14),
                        _buildDisplay(palette, settings),
                        const SizedBox(height: 14),
                        _buildInput(palette, settings),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildPicture(ChoshiPalette palette, ChoshiDeviceSettings settings) {
    final model = gFFI.choshiShaderModel;
    return _card(
      palette,
      'Picture',
      'Sharpening and colour in the live stream',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: kChoshiColorPresets.map((preset) {
              return _chip(
                palette,
                preset.label,
                false,
                () {
                  model
                    ..setSharpness(preset.sharpness)
                    ..setContrast(preset.contrast)
                    ..setBlackLevel(preset.blackLevel)
                    ..setGamma(preset.gamma)
                    ..setSaturation(preset.saturation);
                  _update((s) => s.applyPreset(preset));
                  _persist();
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          _switchRow(
            palette,
            'Smart upscaler',
            'Sharpen edges while the picture is scaled to this screen.',
            settings.cas,
            (value) {
              _update((s) => s.cas = value);
              model.setSharpness(value ? settings.sharpness : 0.0);
              _persist();
            },
          ),
          _switchRow(
            palette,
            'Static frame crispness',
            'Re-sharpen text as soon as the picture stops moving.',
            settings.staticCrisp,
            (value) {
              _update((s) => s.staticCrisp = value);
              _persist();
            },
          ),
          const SizedBox(height: 6),
          _slider(
            palette,
            'Sharpness',
            settings.sharpness,
            '${(settings.sharpness * 100).round()}%',
            (value) {
              _update((s) => s.sharpness = value);
              model.setSharpness(value);
            },
            () => _persist(),
          ),
          _slider(
            palette,
            'Contrast',
            (settings.contrast - 0.5),
            settings.contrast.toStringAsFixed(2),
            (value) {
              _update((s) => s.contrast = 0.5 + value);
              model.setContrast(0.5 + value);
            },
            () => _persist(),
          ),
          _slider(
            palette,
            'Black floor',
            settings.blackLevel / 0.15,
            '${(settings.blackLevel * 100).round()}%',
            (value) {
              _update((s) => s.blackLevel = value * 0.15);
              model.setBlackLevel(value * 0.15);
            },
            () => _persist(),
          ),
          _slider(
            palette,
            'Gamma',
            (settings.gamma - 0.7) / 0.7,
            settings.gamma.toStringAsFixed(2),
            (value) {
              _update((s) => s.gamma = 0.7 + value);
              model.setGamma(0.7 + value);
            },
            () => _persist(),
          ),
          _slider(
            palette,
            'Saturation',
            settings.saturation / 1.5,
            '${(settings.saturation * 100).round()}%',
            (value) {
              _update((s) => s.saturation = value * 1.5);
              model.setSaturation(value * 1.5);
            },
            () => _persist(),
          ),
        ],
      ),
    );
  }

  Widget _buildDisplay(ChoshiPalette palette, ChoshiDeviceSettings settings) {
    return _card(
      palette,
      'Screen',
      'The PC sizes the second screen; these guide it',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _switchRow(
            palette,
            'Match this screen',
            'Ask the PC to use this tablet size, including rotation.',
            settings.autoMatch,
            (value) {
              _update((s) => s.autoMatch = value);
              _persist();
            },
          ),
          _switchRow(
            palette,
            'Keep this screen upright',
            'Ignore rotation changes while the link is running.',
            settings.rotationLocked,
            (value) {
              _update((s) => s.rotationLocked = value);
              _persist();
            },
          ),
          _slider(
            palette,
            'Interface scale',
            (settings.scalePercent - 100) / 100,
            '${settings.scalePercent}%',
            (value) => _update(
              (s) => s.scalePercent = 100 + (value * 100).round(),
            ),
            () => _persist(),
          ),
          const SizedBox(height: 4),
          Text(
            'Interface scale is applied when the link next starts.',
            style: TextStyle(
              fontSize: 10.5,
              height: 1.4,
              color: palette.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInput(ChoshiPalette palette, ChoshiDeviceSettings settings) {
    return _card(
      palette,
      'Input',
      'Pen feel and keyboard routing',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Input mode',
            style: TextStyle(fontSize: 11, color: palette.textMuted),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: ChoshiInputMode.values.map((mode) {
              return _chip(
                palette,
                mode.label,
                settings.inputMode == mode,
                () {
                  _update((s) => s.inputMode = mode);
                  _persist();
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Text(
            'Pressure curve',
            style: TextStyle(fontSize: 11, color: palette.textMuted),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: ChoshiPressureCurve.values.map((curve) {
              return _chip(
                palette,
                curve.label,
                settings.pressureCurve == curve,
                () {
                  _update((s) => s.pressureCurve = curve);
                  _persist();
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          _switchRow(
            palette,
            'Tilt',
            'Send pen tilt to the desktop.',
            settings.tilt,
            (value) {
              _update((s) => s.tilt = value);
              _persist();
            },
          ),
          _switchRow(
            palette,
            'Hover cursor',
            'Show where the pen is before it touches the glass.',
            settings.hoverCursor,
            (value) {
              _update((s) => s.hoverCursor = value);
              _persist();
            },
          ),
          const SizedBox(height: 8),
          Text(
            'Keyboard and mouse',
            style: TextStyle(fontSize: 11, color: palette.textMuted),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: ChoshiKeyboardSource.values.map((source) {
              return _chip(
                palette,
                source.shortLabel,
                settings.keyboardSource == source,
                () {
                  _update((s) => s.keyboardSource = source);
                  _persist();
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 6),
          Text(
            settings.keyboardSource == ChoshiKeyboardSource.hub
                ? 'A keyboard or mouse plugged into this tablet types on the PC.'
                : 'The on-screen keyboard types on the PC while the link runs.',
            style: TextStyle(
              fontSize: 10.5,
              height: 1.4,
              color: palette.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(
    ChoshiPalette palette,
    String title,
    String subtitle,
    Widget child,
  ) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(fontSize: 10.5, color: palette.textMuted),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  Widget _chip(
    ChoshiPalette palette,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? palette.textPrimary : Colors.transparent,
          border: Border.all(
            color: selected ? palette.textPrimary : palette.border,
          ),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: selected ? palette.onAccent : palette.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _switchRow(
    ChoshiPalette palette,
    String label,
    String detail,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.4,
                    color: palette.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _toggle(palette, value, onChanged),
        ],
      ),
    );
  }

  Widget _toggle(
      ChoshiPalette palette, bool value, ValueChanged<bool> onChanged) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onChanged(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 130),
        width: 40,
        height: 22,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: value ? palette.textPrimary : Colors.transparent,
          border: Border.all(
            color: value ? palette.textPrimary : palette.border,
          ),
          borderRadius: BorderRadius.circular(999),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 130),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: value ? palette.onAccent : palette.textMuted,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }

  Widget _slider(
    ChoshiPalette palette,
    String label,
    double value,
    String display,
    ValueChanged<double> onChanged,
    VoidCallback onChangeEnd,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: TextStyle(fontSize: 11, color: palette.textMuted),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 2,
                activeTrackColor: palette.textPrimary,
                inactiveTrackColor: palette.border,
                thumbColor: palette.textPrimary,
                overlayColor: Colors.transparent,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 6,
                ),
                overlayShape: SliderComponentShape.noOverlay,
              ),
              child: Slider(
                value: value.clamp(0.0, 1.0),
                onChanged: onChanged,
                onChangeEnd: (_) => onChangeEnd(),
              ),
            ),
          ),
          SizedBox(
            width: 62,
            child: Text(
              display,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontFamily: ChoshiFonts.mono,
                fontSize: 10,
                color: palette.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
