import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/choshi_theme.dart';
import 'package:flutter_hbb/common/widgets/choshi_suite.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/choshi_shader_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Draggable, auto-collapsing control pill for an Android session.
///
/// The pill carries the five shader sliders when the native surface is live,
/// plus the two input choices the tablet needs during a session (pen/touch and
/// virtual/hub keyboard) and the disconnect action. It folds back to a small
/// handle after a few idle seconds; the handle itself stays draggable.
class ChoshiShaderPanel extends StatefulWidget {
  const ChoshiShaderPanel({
    Key? key,
    this.onDisconnect,
    this.onToggleToolbar,
    this.onVirtualKeyboard,
    this.onHubKeyboard,
  }) : super(key: key);

  final VoidCallback? onDisconnect;
  final VoidCallback? onToggleToolbar;
  final VoidCallback? onVirtualKeyboard;
  final VoidCallback? onHubKeyboard;

  @override
  State<ChoshiShaderPanel> createState() => _ChoshiShaderPanelState();
}

class _ChoshiShaderPanelState extends State<ChoshiShaderPanel> {
  static const double _collapsedWidth = 54;
  static const double _collapsedHeight = 42;
  static const double _panelWidth = 300;
  static const double _panelHeight = 470;

  bool _expanded = false;
  bool _hubKeyboard = false;
  Offset? _position;
  Timer? _autoCollapse;

  @override
  void dispose() {
    _autoCollapse?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!isAndroid) return const SizedBox.shrink();
    final model = gFFI.choshiShaderModel;
    return AnimatedBuilder(
      animation: model,
      builder: (context, _) {
        final palette =
            Theme.of(context).extension<ChoshiPalette>() ?? ChoshiPalette.oled;
        return LayoutBuilder(
          builder: (context, constraints) {
            final size = _sizeFor(constraints);
            final maxWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
            final maxHeight = constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : MediaQuery.sizeOf(context).height;
            final position =
                _position ?? Offset(maxWidth - size.width - 12, 84);
            final left = position.dx
                .clamp(8.0, (maxWidth - size.width - 8).clamp(8.0, 9999.0))
                .toDouble();
            final top = position.dy
                .clamp(8.0, (maxHeight - size.height - 8).clamp(8.0, 9999.0))
                .toDouble();
            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  left: left,
                  top: top,
                  width: size.width,
                  height: size.height,
                  child: _expanded
                      ? _buildPanel(context, model, palette)
                      : _buildPill(palette, model),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Size _sizeFor(BoxConstraints constraints) {
    if (!_expanded) {
      return const Size(_collapsedWidth, _collapsedHeight);
    }
    final available = constraints.maxHeight.isFinite
        ? math.max(240.0, constraints.maxHeight - 16)
        : _panelHeight;
    return Size(_panelWidth, math.min(_panelHeight, available));
  }

  Widget _buildPill(ChoshiPalette palette, ChoshiShaderModel model) {
    return _DragHandle(
      onPanStart: _keepAlive,
      onPanUpdate: (delta) => _move(delta),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _setExpanded(true),
        child: Container(
          decoration: BoxDecoration(
            color: palette.surfaceElevated.withOpacity(0.94),
            border: Border.all(color: palette.border),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.tune, size: 17, color: palette.textPrimary),
              const SizedBox(width: 5),
              ChoshiDot(
                active: model.isSupported && model.hasActiveSurface,
                size: 5,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPanel(
    BuildContext context,
    ChoshiShaderModel model,
    ChoshiPalette palette,
  ) {
    final live = model.isSupported && model.hasActiveSurface;
    return Container(
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          _DragHandle(
            onPanStart: _keepAlive,
            onPanUpdate: (delta) => _move(delta),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 6),
              child: Row(
                children: [
                  Icon(Icons.drag_indicator,
                      size: 16, color: palette.textMuted),
                  const SizedBox(width: 4),
                  Text(
                    'Picture',
                    style: TextStyle(
                      fontFamily: ChoshiFonts.ui,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ChoshiMonoText(
                      live ? 'NATIVE TEXTURE' : 'SOFTWARE DECODE',
                      size: 8,
                      letterSpacing: 1.1,
                    ),
                  ),
                  _PanelIconButton(
                    icon: Icons.restart_alt,
                    color: palette.textSecondary,
                    onPressed: live ? model.resetParams : null,
                  ),
                  _PanelIconButton(
                    icon: Icons.close,
                    color: palette.textSecondary,
                    onPressed: () => _setExpanded(false),
                  ),
                ],
              ),
            ),
          ),
          const ChoshiHairline(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (live) ...[
                    _ShaderSlider(
                      label: translate('Sharpness'),
                      value: model.sharpness,
                      min: ChoshiShaderModel.minSharpness,
                      max: ChoshiShaderModel.maxSharpness,
                      palette: palette,
                      onChanged: (v) {
                        model.setSharpness(v);
                        _keepAlive();
                      },
                    ),
                    _ShaderSlider(
                      label: translate('Contrast'),
                      value: model.contrast,
                      min: ChoshiShaderModel.minContrast,
                      max: ChoshiShaderModel.maxContrast,
                      palette: palette,
                      onChanged: (v) {
                        model.setContrast(v);
                        _keepAlive();
                      },
                    ),
                    _ShaderSlider(
                      label: translate('Black floor'),
                      value: model.blackLevel,
                      min: ChoshiShaderModel.minBlackLevel,
                      max: ChoshiShaderModel.maxBlackLevel,
                      palette: palette,
                      onChanged: (v) {
                        model.setBlackLevel(v);
                        _keepAlive();
                      },
                    ),
                    _ShaderSlider(
                      label: translate('Gamma'),
                      value: model.gamma,
                      min: ChoshiShaderModel.minGamma,
                      max: ChoshiShaderModel.maxGamma,
                      palette: palette,
                      onChanged: (v) {
                        model.setGamma(v);
                        _keepAlive();
                      },
                    ),
                    _ShaderSlider(
                      label: translate('Saturation'),
                      value: model.saturation,
                      min: ChoshiShaderModel.minSaturation,
                      max: ChoshiShaderModel.maxSaturation,
                      palette: palette,
                      onChanged: (v) {
                        model.setSaturation(v);
                        _keepAlive();
                      },
                    ),
                  ] else
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ChoshiMonoText(
                        'Native shader inactive · decoder falls back to software',
                        size: 9,
                        maxLines: 2,
                      ),
                    ),
                  const SizedBox(height: 4),
                  ChoshiSegment(
                    left: 'PEN',
                    right: 'TOUCH',
                    leftSelected: !gFFI.ffiModel.touchMode,
                    leftIcon: Icons.edit,
                    rightIcon: Icons.touch_app,
                    onChanged: (pen) {
                      if (pen == gFFI.ffiModel.touchMode) {
                        gFFI.ffiModel.toggleTouchMode();
                        bind.mainSetLocalOption(
                          key: kOptionTouchMode,
                          value: gFFI.ffiModel.touchMode ? 'Y' : 'N',
                        );
                      }
                      setState(() {});
                      _keepAlive();
                    },
                  ),
                  const SizedBox(height: 8),
                  ChoshiSegment(
                    left: 'VIRTUAL',
                    right: 'HUB',
                    leftSelected: !_hubKeyboard,
                    leftIcon: Icons.keyboard,
                    rightIcon: Icons.keyboard_alt_outlined,
                    onChanged: (virtual) {
                      setState(() => _hubKeyboard = !virtual);
                      if (virtual) {
                        widget.onVirtualKeyboard?.call();
                      } else {
                        widget.onHubKeyboard?.call();
                      }
                      _keepAlive();
                    },
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoshiPillButton(
                        label: 'Toolbar',
                        icon: Icons.more_horiz,
                        compact: true,
                        onPressed: widget.onToggleToolbar,
                      ),
                      ChoshiPillButton(
                        label: 'Disconnect',
                        icon: Icons.link_off,
                        compact: true,
                        danger: true,
                        onPressed: widget.onDisconnect,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _setExpanded(bool expanded) {
    if (!mounted) return;
    setState(() => _expanded = expanded);
    _keepAlive();
  }

  void _keepAlive() {
    _autoCollapse?.cancel();
    if (!_expanded) return;
    _autoCollapse = Timer(const Duration(seconds: 7), () {
      if (mounted && _expanded) {
        setState(() => _expanded = false);
      }
    });
  }

  void _move(Offset delta) {
    final size = MediaQuery.sizeOf(context);
    final width = _expanded ? _panelWidth : _collapsedWidth;
    final height = _expanded ? _panelHeight : _collapsedHeight;
    final current = _position ?? Offset(size.width - width - 12, 84);
    final next = current + delta;
    setState(() {
      _position = Offset(
        next.dx
            .clamp(8.0, (size.width - width - 8).clamp(8.0, 9999.0))
            .toDouble(),
        next.dy
            .clamp(8.0, (size.height - height - 8).clamp(8.0, 9999.0))
            .toDouble(),
      );
    });
  }
}

class _DragHandle extends StatelessWidget {
  const _DragHandle({
    required this.child,
    required this.onPanUpdate,
    this.onPanStart,
  });

  final Widget child;
  final ValueChanged<Offset> onPanUpdate;
  final VoidCallback? onPanStart;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: onPanStart == null ? null : (_) => onPanStart!(),
      onPanUpdate: (details) => onPanUpdate(details.delta),
      child: child,
    );
  }
}

class _PanelIconButton extends StatelessWidget {
  const _PanelIconButton({
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(
          icon,
          size: 17,
          color: onPressed == null ? color.withOpacity(0.35) : color,
        ),
      ),
    );
  }
}

class _ShaderSlider extends StatelessWidget {
  const _ShaderSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.palette,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ChoshiPalette palette;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label.toUpperCase(),
                style: TextStyle(
                  fontSize: 9,
                  letterSpacing: 1.2,
                  color: palette.textSecondary,
                ),
              ),
            ),
            Text(
              value.toStringAsFixed(2),
              style: TextStyle(
                fontSize: 10,
                fontFamily: 'monospace',
                color: palette.textMuted,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderThemeData(
            trackHeight: 2,
            activeTrackColor: palette.textPrimary,
            inactiveTrackColor: palette.border,
            thumbColor: palette.textPrimary,
            overlayShape: SliderComponentShape.noOverlay,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
          ),
          child: Slider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
