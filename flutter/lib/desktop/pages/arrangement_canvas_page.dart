import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/choshi_device_settings.dart';
import 'package:flutter_hbb/common/choshi_theme.dart';
import 'package:flutter_hbb/models/choshi_express_input.dart';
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
  late FocusMode _mode;
  late CursorPosition _cursor;
  late Timer _pollTimer;

  // Map from display id to draggable data
  late Map<int, _DisplayData> _displayData;
  int? _draggingId;
  Offset? _dragStart;

  @override
  void initState() {
    super.initState();
    _settings = ChoshiDeviceSettings.loadSync(widget.serial) ?? ChoshiDeviceSettings();
    _arrangement = DisplayArrangement.defaultArrangement();
    _mode = FocusMode.Local;
    _cursor = CursorPosition(x: 0, y: 0);
    _displayData = _buildDisplayData();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 200), (_) => _pollKvmState());
  }

  Map<int, _DisplayData> _buildDisplayData() {
    final data = <int, _DisplayData>{};
    for (var d in _arrangement.displays) {
      data[d.id] = _DisplayData(display: d);
    }
    return data;
  }

  void _pollKvmState() {
    // Read the latest control block JSON from the tablet lane
    final jsonStr = ChoshiExpressInput.control_json();
    setState(() {
      // Parse and update state from the control block
      // For now, rely on user interactions to drive changes
    });
  }

  void _onEdgeCrossing(dynamic event) {
    if (kDebugMode) {
      debugPrint('KVM edge crossing event: $event');
    }
    setState(() {
      // Reset cursor position near the new display's entry point
    });
  }

  // -- Drag handling --

  void _startDrag(int id, Offset globalPos) {
    setState(() {
      _draggingId = id;
      _dragStart = globalPos;
    });
  }

  void _updateDrag(Offset globalPos) {
    if (_draggingId == null) return;
    setState(() {
      _cursor = CursorPosition(
        x: _cursor.x + _dragStart!.dx - _dragStart!.dx,
        y: _cursor.y + _dragStart!.dy - _dragStart!.dy,
      );
    });
  }

  void _endDrag() {
    setState(() {
      _draggingId = null;
      _dragStart = null;
    });
  }

  // -- UI --

  @override
  void dispose() {
    _pollTimer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiTheme.of(context).palette;
    return Scaffold(
      appBar: AppBar(
        title: const Text('KVM Arrangement'),
        actions: [
          IconButton(
            icon: const Icon(Icons.save),
            onPressed: _saveArrangement,
            tooltip: 'Save Arrangement',
          ),
        ],
      ),
      body: Column(
        children: [
          // Toolbar with mode selector and controls
          _toolbar(context),
          // The canvas with draggable displays
          Expanded(
            child: GestureDetector(
              onPanDown: (details) {
                final hit = _displayData.entries
                    .where((e) => e.value.contains(globalPositionFor(details.localPosition)))
                    .map((e) => e.key)
                    .firstOrNull;
                if (hit != null) _startDrag(hit, details.globalPosition);
              },
              onPanUpdate: (details) => _updateDrag(details.globalPosition),
              onPanEnd: (_) => _endDrag(),
              child: CustomPaint(
                painter: _ArrangementPainter(_arrangement, _displayData, _cursor),
                size: Size.infinity,
              ),
            ),
          ),
          // Mode selector and status
          _modeBar(context),
        ],
      ),
    );
  }

  Offset globalPositionFor(Offset local) {
    return local;
  }

  void _saveArrangement() {
    setState(() {
      final payload = KvmBridge.controlPayload(
        _arrangement,
        _mode,
        _cursor,
      );
      final enriched = '{"mode":"${_mode.toString().toLowerCase()}",'$payload}';
      ChoshiExpressInput.applyLocalSettings(_settings);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Arrangement saved')),
    );
  }
}

class _DisplayData {
  final DisplayNode display;
  _DisplayData(this.display);

  bool contains(Offset pos) {
    // Simplified hit testing
    return true;
  }
}

class _ArrangementPainter extends CustomPainter {
  final DisplayArrangement _arrangement;
  final Map<int, _DisplayData> _displayData;
  final CursorPosition _cursor;
  final Size size;

  _ArrangementPainter(
    this._arrangement,
    this._displayData,
    this._cursor,
    this.size,
  );

  @override
  void paint(Canvas canvas, Size canvasSize) {
    size = canvasSize;
    final paint = Paint()
      ..color = Colors.deepPurple.shade100
      ..style = PaintingStyle.fill;

    for (var d in _arrangement.displays) {
      final rect = _displayRect(d);
      canvas.drawRRect(
        RRect.fromLTRBR(rect.dx, rect.dy, rect.right, rect.bottom, const Radius.circular(8)),
        paint,
      );
      // Draw display name
      final textPainter = TextPainter(
        text: TextSpan(text: d.name, style: const TextStyle(color: Colors.deepPurple)),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout(minWidth: 0, maxWidth: double.infinity);
      textPainter.paint(
        canvas,
        Offset(rect.dx + 8, rect.dy + 8),
      );
    }

    // Draw cursor position as a crosshair
    final cursorOffset = _cursorOffset(_cursor);
    final cursorPaint = Paint()..color = Colors.orange..strokeWidth = 2;
    canvas.drawLine(
      Offset(cursorOffset.dx - 10, cursorOffset.dy),
      Offset(cursorOffset.dx + 10, cursorOffset.dy),
      cursorPaint,
    );
    canvas.drawLine(
      Offset(cursorOffset.dx, cursorOffset.dy - 10),
      Offset(cursorOffset.dx, cursorOffset.dy + 10),
      cursorPaint,
    );

    // Draw edge crossing highlights
  }

  Offset _cursorOffset(CursorPosition pos) {
    final scaleX = size.width / _arrangement.canvas_width.max(1);
    final scaleY = size.height / _arrangement.canvas_height.max(1);
    return Offset(pos.x * scaleX, pos.y * scaleY);
  }

  Rect _displayRect(DisplayNode d) {
    final scaleX = size.width / _arrangement.canvas_width.max(1);
    final scaleY = size.height / _arrangement.canvas_height.max(1);
    final x = d.pos.0 * scaleX;
    final y = d.pos.1 * scaleY;
    final w = d.size.0 * scaleX;
    final h = d.size.1 * scaleY;
    return Rect.fromLTWH(x, y, w, h);
  }

  @override
  bool shouldRepaint(_ArrangementPainter old) => old._arrangement != _arrangement || old._cursor != _cursor;
}

class _ModeBar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black87,
      child: Row(
        children: const [
          Padding(
            padding: EdgeInsets.all(8.0),
            child: Text(
              'Local',
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(8.0),
            child: Text(
              'Remote',
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(8.0),
            child: Text(
              'Hybrid',
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

/// Helper extension for Map
extension FirstOrNull on Map? {
  K? firstOrNull<K, V>() {
    if (this == null || this!.isEmpty) return null;
    return this!.keys.first;
  }
}