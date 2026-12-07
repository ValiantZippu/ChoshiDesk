import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/choshi_device_settings.dart';
import 'package:flutter_hbb/common/choshi_session.dart';
import 'package:flutter_hbb/common/choshi_theme.dart';
import 'package:flutter_hbb/common/widgets/choshi_suite.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Full per-device control surface for the Windows shell.
///
/// Every control belongs to the selected serial: switching devices in the
/// sidebar reloads a different settings row, so two tablets can run different
/// sizes, colours and input behaviour at once. Resolution presets go through
/// [onApplyPreset] to the engine; the remaining values are stored per device
/// and are read back when that device is selected again.
class ChoshiDevicePanel extends StatefulWidget {
  const ChoshiDevicePanel({
    Key? key,
    required this.serial,
    required this.device,
    this.presets = const <Map<String, dynamic>>[],
    this.busy = false,
    this.onApplyPreset,
    this.onChanged,
  }) : super(key: key);

  final String serial;
  final ChoshiDeviceSession? device;
  final List<Map<String, dynamic>> presets;
  final bool busy;
  final void Function(Map<String, dynamic> preset)? onApplyPreset;
  final VoidCallback? onChanged;

  @override
  State<ChoshiDevicePanel> createState() => _ChoshiDevicePanelState();
}

class _ChoshiDevicePanelState extends State<ChoshiDevicePanel> {
  ChoshiDeviceSettings? _settings;
  int _reloadToken = 0;
  Timer? _controlDebounce;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ChoshiDevicePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.serial != widget.serial) _load();
  }

  Future<void> _load() async {
    final token = ++_reloadToken;
    final loaded = await ChoshiDeviceSettings.load(widget.serial);
    if (!mounted || token != _reloadToken) return;
    setState(() => _settings = loaded);
    _pushControl();
  }

  void _update(void Function(ChoshiDeviceSettings settings) change) {
    final settings = _settings;
    if (settings == null) return;
    setState(() => change(settings));
    widget.onChanged?.call();
    _controlDebounce?.cancel();
    _controlDebounce = Timer(const Duration(milliseconds: 120), _pushControl);
  }

  void _persist() {
    final settings = _settings;
    if (settings == null) return;
    unawaited(settings.save(widget.serial));
    _pushControl();
  }

  /// Sends the stored picture and input block to this device's tablet, and
  /// pins the encoder target. Settings are pushed when the Device panel is
  /// opened or changed.
  void _pushControl() {
    final settings = _settings;
    if (settings == null) return;
    final serial = widget.serial.trim();
    if (serial.isEmpty) return;
    bind.choshiControlSend(
      serial: serial,
      payload: jsonEncode(settings.toControlJson()),
    );
    bind.choshiBitrateManual(
      kbps: settings.bitrateAuto ? 0 : settings.bitrateMbps * 1000,
    );
  }

  @override
  void dispose() {
    _controlDebounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    final settings = _settings;
    final device = widget.device;
    if (settings == null) {
      return _Panel(
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: palette.textMuted,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'Loading device settings',
              style: TextStyle(fontSize: 12, color: palette.textMuted),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildDisplay(palette, settings, device),
        const SizedBox(height: 16),
        _buildPicture(palette, settings),
        const SizedBox(height: 16),
        _buildStreamAndInput(palette, settings),
      ],
    );
  }

  Widget _buildDisplay(
    ChoshiPalette palette,
    ChoshiDeviceSettings settings,
    ChoshiDeviceSession? device,
  ) {
    final panel = device?.panel;
    final presets = widget.presets;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Display and scaling',
            subtitle: panel == null
                ? 'Waiting for the tablet to report its screen'
                : 'Tablet reports ${panel.label} · ${panel.orientation}',
            trailing: ChoshiDot(
              active: panel != null,
              size: 6,
              color: panel != null ? palette.textSecondary : null,
            ),
          ),
          const SizedBox(height: 14),
          _SwitchRow(
            label: 'Match the tablet screen',
            detail:
                'Use the size the tablet reports, including rotation changes.',
            value: settings.autoMatch,
            onChanged: (value) => _update((s) {
              s.autoMatch = value;
              if (value && panel != null && widget.onApplyPreset != null) {
                widget.onApplyPreset!({
                  'width': panel.modeWidth,
                  'height': panel.modeHeight,
                  'refresh_hz': settings.refreshHz,
                  'label': panel.label,
                });
              }
            }),
          ),
          const SizedBox(height: 12),
          _Label('Resolution'),
          const SizedBox(height: 7),
          if (presets.isEmpty)
            Text(
              'Sizes appear once the tablet is attached to a display.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: palette.textMuted,
              ),
            )
          else
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: presets.map((preset) {
                final width = (preset['width'] as num?)?.toInt() ?? 0;
                final height = (preset['height'] as num?)?.toInt() ?? 0;
                final selected = panel == null
                    ? settings.width == width && settings.height == height
                    : panel.modeWidth == width && panel.modeHeight == height;
                return _Choice(
                  label: preset['label']?.toString() ?? '$width x $height',
                  selected: selected,
                  onTap: widget.busy || widget.onApplyPreset == null
                      ? null
                      : () {
                          _update((s) {
                            s.width = width;
                            s.height = height;
                          });
                          widget.onApplyPreset!(preset);
                        },
                );
              }).toList(),
            ),
          const SizedBox(height: 14),
          _Label('Refresh rate'),
          const SizedBox(height: 7),
          Wrap(
            spacing: 7,
            children: [60, 90, 120].map((hz) {
              return _Choice(
                label: '$hz Hz',
                selected: settings.refreshHz == hz,
                onTap: () {
                  _update((s) => s.refreshHz = hz);
                  _persist();
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          _SwitchRow(
            label: 'Extend the desktop',
            detail: settings.extend
                ? 'Windows extends onto the tablet as a second screen.'
                : 'The tablet mirrors the main screen instead.',
            value: settings.extend,
            onChanged: (value) {
              _update((s) => s.extend = value);
              _persist();
            },
          ),
          const SizedBox(height: 4),
          _SwitchRow(
            label: 'Keep the tablet upright',
            detail: 'Ignore rotation changes while the link is running.',
            value: settings.rotationLocked,
            onChanged: (value) {
              _update((s) => s.rotationLocked = value);
              _persist();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPicture(ChoshiPalette palette, ChoshiDeviceSettings settings) {
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Picture',
            subtitle: 'Sharpening and colour for this tablet',
            trailing: ChoshiIconButton(
              icon: Icons.restart_alt,
              tooltip: 'Reset to standard',
              size: 16,
              onPressed: () {
                _update((s) => s.applyPreset(kChoshiColorPresets.first));
                _persist();
              },
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: kChoshiColorPresets.map((preset) {
              final selected =
                  (settings.sharpness - preset.sharpness).abs() < 0.001 &&
                      (settings.contrast - preset.contrast).abs() < 0.001 &&
                      (settings.blackLevel - preset.blackLevel).abs() < 0.001 &&
                      (settings.gamma - preset.gamma).abs() < 0.001 &&
                      (settings.saturation - preset.saturation).abs() < 0.001;
              return _Choice(
                label: preset.label,
                selected: selected,
                onTap: () {
                  _update((s) => s.applyPreset(preset));
                  _persist();
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          _SwitchRow(
            label: 'Smart upscaler',
            detail: 'Sharpens edges as the picture is scaled to the panel.',
            value: settings.cas,
            onChanged: (value) {
              _update((s) => s.cas = value);
              _persist();
            },
          ),
          _SwitchRow(
            label: 'Static frame crispness',
            detail: 'Re-sharpens text the moment the picture stops moving.',
            value: settings.staticCrisp,
            onChanged: (value) {
              _update((s) => s.staticCrisp = value);
              _persist();
            },
          ),
          const SizedBox(height: 8),
          _SliderRow(
            label: 'Sharpness',
            value: settings.sharpness,
            display: '${(settings.sharpness * 100).round()}%',
            onChanged: (value) => _update((s) => s.sharpness = value),
            onChangeEnd: (_) => _persist(),
          ),
          _SliderRow(
            label: 'Contrast',
            value: (settings.contrast - 0.5) / 1.0,
            display: settings.contrast.toStringAsFixed(2),
            onChanged: (value) => _update((s) => s.contrast = 0.5 + value),
            onChangeEnd: (_) => _persist(),
          ),
          _SliderRow(
            label: 'Black floor',
            value: settings.blackLevel / 0.15,
            display: '${(settings.blackLevel * 100).round()}%',
            onChanged: (value) => _update((s) => s.blackLevel = value * 0.15),
            onChangeEnd: (_) => _persist(),
          ),
          _SliderRow(
            label: 'Gamma',
            value: (settings.gamma - 0.7) / 0.7,
            display: settings.gamma.toStringAsFixed(2),
            onChanged: (value) => _update((s) => s.gamma = 0.7 + value),
            onChangeEnd: (_) => _persist(),
          ),
          _SliderRow(
            label: 'Saturation',
            value: settings.saturation / 1.5,
            display: '${(settings.saturation * 100).round()}%',
            onChanged: (value) => _update((s) => s.saturation = value * 1.5),
            onChangeEnd: (_) => _persist(),
          ),
        ],
      ),
    );
  }

  Widget _buildStreamAndInput(
    ChoshiPalette palette,
    ChoshiDeviceSettings settings,
  ) {
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Stream and input',
            subtitle: 'Bandwidth, pen feel and keyboard routing',
          ),
          const SizedBox(height: 14),
          _SwitchRow(
            label: 'Adapt bitrate automatically',
            detail:
                'Follow the measured cable speed instead of a fixed ceiling.',
            value: settings.bitrateAuto,
            onChanged: (value) {
              _update((s) => s.bitrateAuto = value);
              _persist();
            },
          ),
          if (!settings.bitrateAuto)
            _SliderRow(
              label: 'Bitrate',
              value: (settings.bitrateMbps - 10) / 140,
              display: '${settings.bitrateMbps} Mbps',
              onChanged: (value) =>
                  _update((s) => s.bitrateMbps = 10 + (value * 140).round()),
              onChangeEnd: (_) => _persist(),
            ),
          _SwitchRow(
            label: 'Low-latency mode',
            detail: 'Favour the newest frame over a deep queue.',
            value: settings.lowLatency,
            onChanged: (value) {
              _update((s) => s.lowLatency = value);
              _persist();
            },
          ),
          const SizedBox(height: 14),
          _Label('Input mode'),
          const SizedBox(height: 7),
          _Segmented<ChoshiInputMode>(
            values: ChoshiInputMode.values,
            selected: settings.inputMode,
            labelOf: (mode) => mode.shortLabel,
            onChanged: (mode) {
              _update((s) => s.inputMode = mode);
              _persist();
            },
          ),
          const SizedBox(height: 16),
          _Label('Pressure curve'),
          const SizedBox(height: 7),
          _Segmented<ChoshiPressureCurve>(
            values: ChoshiPressureCurve.values,
            selected: settings.pressureCurve,
            labelOf: (curve) => curve.label,
            onChanged: (curve) {
              _update((s) => s.pressureCurve = curve);
              _persist();
            },
          ),
          const SizedBox(height: 12),
          _SwitchRow(
            label: 'Tilt and rotation',
            detail: 'Pass pen tilt through to the desktop.',
            value: settings.tilt,
            onChanged: (value) {
              _update((s) => s.tilt = value);
              _persist();
            },
          ),
          _SwitchRow(
            label: 'Hover cursor',
            detail: 'Show where the pen is before it touches the glass.',
            value: settings.hoverCursor,
            onChanged: (value) {
              _update((s) => s.hoverCursor = value);
              _persist();
            },
          ),
          const SizedBox(height: 14),
          _Label('Keyboard and mouse'),
          const SizedBox(height: 7),
          _Segmented<ChoshiKeyboardSource>(
            values: ChoshiKeyboardSource.values,
            selected: settings.keyboardSource,
            labelOf: (source) => source.shortLabel,
            onChanged: (source) {
              _update((s) => s.keyboardSource = source);
              _persist();
            },
          ),
          const SizedBox(height: 8),
          Text(
            settings.keyboardSource == ChoshiKeyboardSource.hub
                ? 'A keyboard or mouse plugged into the tablet is passed '
                    'through to Windows.'
                : 'Typing uses the tablet keyboard; the desktop keeps its own '
                    'keyboard and mouse.',
            style: TextStyle(
              fontSize: 11,
              height: 1.45,
              color: palette.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }
}

class _PanelHeader extends StatelessWidget {
  const _PanelHeader({required this.title, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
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
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: TextStyle(fontSize: 11, color: palette.textMuted),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.3,
        color: palette.textMuted,
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.label,
    required this.detail,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String detail;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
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
                    fontSize: 11,
                    height: 1.4,
                    color: palette.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          _Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onChanged(!value),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          width: 34,
          height: 19,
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
              width: 13,
              height: 13,
              decoration: BoxDecoration(
                color: value ? palette.onAccent : palette.textMuted,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.display,
    required this.onChanged,
    this.onChangeEnd,
  });

  final String label;
  final double value;
  final String display;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          SizedBox(
            width: 92,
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
                  enabledThumbRadius: 5,
                  disabledThumbRadius: 4,
                ),
                overlayShape: SliderComponentShape.noOverlay,
              ),
              child: Slider(
                value: value.clamp(0.0, 1.0),
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
          ),
          SizedBox(
            width: 72,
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

class _Segmented<T> extends StatelessWidget {
  const _Segmented({
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.onChanged,
  });

  final List<T> values;
  final T selected;
  final String Function(T value) labelOf;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 7,
      runSpacing: 7,
      children: values.map((value) {
        return _Choice(
          label: labelOf(value),
          selected: value == selected,
          onTap: () => onChanged(value),
        );
      }).toList(),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return MouseRegion(
      cursor:
          onTap == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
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
      ),
    );
  }
}
