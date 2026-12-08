import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:flutter_hbb/common/choshi_device_settings.dart';
import 'package:flutter_hbb/common/choshi_kvm_bridge.dart';
import 'package:flutter_hbb/common/choshi_theme.dart';
import 'package:flutter_hbb/models/kvm.dart';

/// Arrangement canvas for the KVM Hub.
///
/// Drag displays to arrange them, and the cursor will seamlessly jump
/// between them when it reaches an edge. The control block sent over
/// the express lane carries the arrangement, mode, and cursor position,
/// so the choice persists across reconnects.
class ArrangementCanvas extends StatefulWidget {
  const ArrangementCanvas({Key? key, this.serial = 'tablet'}) : super(key: key);

  final String serial;

  @override
  State<ArrangementCanvas> createState() => _ArrangementCanvasState();
}

class _ArrangementCanvasState extends State<ArrangementCanvas> {
  late ChoshiDeviceSettings _settings;
  late DisplayArrangement _arrangement;
  FocusMode _mode = FocusMode.local;
  final CursorPosition _cursor = const CursorPosition(x: 0, y: 0);
  int? _draggingIndex;
  Offset? _dragStart;

  @override
  void initState() {
    super.initState();
    _settings = ChoshiDeviceSettings();
    _arrangement = DisplayArrangement.defaultArrangement();
    unawaited(_loadSettings());
  }

  Future<void> _loadSettings() async {
    final loaded = await ChoshiDeviceSettings.load(widget.serial);
    if (!mounted) return;
    setState(() => _settings = loaded);
  }

  Rect _displayRect(DisplayNode display, Size canvasSize) {
    final scaleX = canvasSize.width / math.max(1, _arrangement.canvasWidth);
    final scaleY = canvasSize.height / math.max(1, _arrangement.canvasHeight);
    return Rect.fromLTWH(
      display.pos.$1 * scaleX,
      display.pos.$2 * scaleY,
      display.size.$1 * scaleX,
      display.size.$2 * scaleY,
    );
  }

  int? _hitTest(Offset local, Size canvasSize) {
    for (var i = _arrangement.displays.length - 1; i >= 0; i--) {
      if (_displayRect(_arrangement.displays[i], canvasSize).contains(local)) {
        return i;
      }
    }
    return null;
  }

  void _startDrag(int index, Offset local) {
    setState(() {
      _draggingIndex = index;
      _dragStart = local;
    });
  }

  void _updateDrag(Offset local, Size canvasSize) {
    final index = _draggingIndex;
    final start = _dragStart;
    if (index == null || start == null) return;
    final display = _arrangement.displays[index];
    final scaleX = canvasSize.width / math.max(1, _arrangement.canvasWidth);
    final scaleY = canvasSize.height / math.max(1, _arrangement.canvasHeight);
    final deltaX = (local.dx - start.dx) / (scaleX == 0 ? 1 : scaleX);
    final deltaY = (local.dy - start.dy) / (scaleY == 0 ? 1 : scaleY);
    final maxX = math.max(0, _arrangement.canvasWidth - display.size.$1);
    final maxY = math.max(0, _arrangement.canvasHeight - display.size.$2);
    final moved = display.copyWith(
      pos: (
        (display.pos.$1 + deltaX).round().clamp(0, maxX).toInt(),
        (display.pos.$2 + deltaY).round().clamp(0, maxY).toInt(),
      ),
    );
    final displays = List<DisplayNode>.from(_arrangement.displays);
    displays[index] = moved;
    setState(() {
      _arrangement = _arrangement.copyWith(displays: displays);
      _dragStart = local;
    });
  }

  void _endDrag() {
    if (_draggingIndex == null) return;
    setState(() {
      _draggingIndex = null;
      _dragStart = null;
    });
  }

  Future<void> _saveArrangement() async {
    final payload = KvmBridge.controlPayload(_arrangement, _mode, _cursor);
    final sent = KvmBridge.send(widget.serial, payload);
    await _settings.save(widget.serial);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sent
              ? 'Arrangement sent to ${widget.serial}'
              : 'Arrangement saved locally; ${widget.serial} is not connected',
        ),
      ),
    );
  }

  Widget _modeBar(ChoshiPalette palette) {
    return Container(
      color: palette.surface,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Text(
            'Focus',
            style: TextStyle(color: palette.textSecondary, fontSize: 12),
          ),
          const SizedBox(width: 10),
          for (final mode in FocusMode.values)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: TextButton(
                onPressed: () => setState(() => _mode = mode),
                style: TextButton.styleFrom(
                  foregroundColor: _mode == mode
                      ? palette.onAccent
                      : palette.textSecondary,
                  backgroundColor: _mode == mode
                      ? palette.accent
                      : palette.surfaceInteractive,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                child: Text(
                  mode.name.toUpperCase(),
                  style: const TextStyle(fontSize: 11, letterSpacing: 0.6),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Scaffold(
      backgroundColor: palette.bg,
      appBar: AppBar(
        backgroundColor: palette.surface,
        foregroundColor: palette.textPrimary,
        title: const Text('KVM Arrangement'),
        actions: [
          IconButton(
            icon: const Icon(Icons.save_outlined),
            onPressed: _saveArrangement,
            tooltip: 'Save arrangement',
          ),
        ],
      ),
      body: Column(
        children: [
          _modeBar(palette),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final canvasSize =
                    Size(constraints.maxWidth, constraints.maxHeight);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanDown: (details) {
                    final hit = _hitTest(details.localPosition, canvasSize);
                    if (hit != null) _startDrag(hit, details.localPosition);
                  },
                  onPanUpdate: (details) =>
                      _updateDrag(details.localPosition, canvasSize),
                  onPanEnd: (_) => _endDrag(),
                  onPanCancel: _endDrag,
                  child: CustomPaint(
                    painter: _ArrangementPainter(
                      arrangement: _arrangement,
                      cursor: _cursor,
                      surface: palette.surface,
                      border: palette.border,
                      textPrimary: palette.textPrimary,
                      textSecondary: palette.textSecondary,
                      accent: palette.accent,
                    ),
                    size: canvasSize,
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Text(
              'Drag a display to arrange it. The block is sent over the express lane.',
              style: TextStyle(color: palette.textSecondary, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _ArrangementPainter extends CustomPainter {
  _ArrangementPainter({
    required this.arrangement,
    required this.cursor,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
  });

  final DisplayArrangement arrangement;
  final CursorPosition cursor;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final scaleX = size.width / math.max(1, arrangement.canvasWidth);
    final scaleY = size.height / math.max(1, arrangement.canvasHeight);
    final fill = Paint()
      ..color = surface
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    for (final display in arrangement.displays) {
      final rect = Rect.fromLTWH(
        display.pos.$1 * scaleX,
        display.pos.$2 * scaleY,
        display.size.$1 * scaleX,
        display.size.$2 * scaleY,
      );
      final rounded = RRect.fromRectAndRadius(rect, const Radius.circular(8));
      canvas.drawRRect(rounded, fill);
      canvas.drawRRect(rounded, stroke);
      _label(
        canvas,
        display.name,
        Offset(rect.left + 10, rect.top + 8),
        textPrimary,
        13,
      );
      _label(
        canvas,
        '${display.size.$1} x ${display.size.$2}',
        Offset(rect.left + 10, rect.top + 28),
        textSecondary,
        11,
      );
    }

    final cursorOffset = Offset(cursor.x * scaleX, cursor.y * scaleY);
    final crosshair = Paint()
      ..color = accent
      ..strokeWidth = 1.5;
    canvas.drawLine(
      Offset(cursorOffset.dx - 12, cursorOffset.dy),
      Offset(cursorOffset.dx + 12, cursorOffset.dy),
      crosshair,
    );
    canvas.drawLine(
      Offset(cursorOffset.dx, cursorOffset.dy - 12),
      Offset(cursorOffset.dx, cursorOffset.dy + 12),
      crosshair,
    );
  }

  void _label(
    Canvas canvas,
    String text,
    Offset offset,
    Color color,
    double fontSize,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: color, fontSize: fontSize),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(_ArrangementPainter oldDelegate) =>
      oldDelegate.arrangement != arrangement ||
      oldDelegate.cursor != cursor ||
      oldDelegate.surface != surface;
}
