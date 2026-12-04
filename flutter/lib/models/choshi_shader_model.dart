import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A Flutter texture produced by one Android display's native decoder.
@immutable
class ChoshiVideoSurface {
  const ChoshiVideoSurface({
    required this.display,
    required this.textureId,
    required this.width,
    required this.height,
  });

  final int display;
  final int textureId;
  final int width;
  final int height;

  Size get size => Size(width.toDouble(), height.toDouble());
}

/// Live controller for the Android hardware-decoder shader.
///
/// All five values are pushed over [MethodChannel] as plain floats. Kotlin
/// stores them in a volatile parameter object read once per GL frame, so
/// changing a slider never touches a codec, a surface or a frame callback.
class ChoshiShaderModel extends ChangeNotifier {
  static const String channelName = 'choshi/video';
  static const MethodChannel _channel = MethodChannel(channelName);

  static const double minSharpness = 0.0;
  static const double maxSharpness = 1.0;
  static const double minContrast = 0.5;
  static const double maxContrast = 1.5;
  static const double minBlackLevel = 0.0;
  static const double maxBlackLevel = 0.15;
  static const double minGamma = 0.7;
  static const double maxGamma = 1.4;
  static const double minSaturation = 0.0;
  static const double maxSaturation = 1.5;

  double _sharpness = 0.55;
  double _contrast = 1.0;
  double _blackLevel = 0.02;
  double _gamma = 1.0;
  double _saturation = 1.0;

  final Map<int, ChoshiVideoSurface> _surfaces = <int, ChoshiVideoSurface>{};
  bool _started = false;
  int? _display;
  String? _lastHint;
  int _startRetryAfter = 0;
  bool _paramFrameQueued = false;
  bool _disposed = false;

  ChoshiShaderModel() {
    _channel.setMethodCallHandler(_handleCall);
  }

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get started => _started;

  int? get display => _display;

  double get sharpness => _sharpness;
  double get contrast => _contrast;
  double get blackLevel => _blackLevel;
  double get gamma => _gamma;
  double get saturation => _saturation;

  ChoshiVideoSurface? surfaceFor(int display) => _surfaces[display];

  ChoshiVideoSurface? get activeSurface =>
      _display == null ? null : _surfaces[_display!];

  bool get hasActiveSurface => activeSurface != null;

  Future<void> start({
    required int display,
    required int width,
    required int height,
  }) async {
    if (_disposed) return;
    if (!isSupported) return;
    if (DateTime.now().millisecondsSinceEpoch < _startRetryAfter) return;
    final hint = '$display:$width:$height';
    if (_started && display == _display && hint == _lastHint) return;
    _started = true;
    _display = display;
    _lastHint = hint;
    try {
      await _channel.invokeMethod<void>('start', <String, Object?>{
        'display': display,
        'width': width,
        'height': height,
      });
      await _pushParamsNow();
    } on MissingPluginException {
      _backOffStart();
    } on PlatformException catch (e) {
      debugPrint('choshi video start failed: ${e.message}');
      _backOffStart();
    }
  }

  /// Register another display while keeping the existing sessions alive.
  Future<void> selectDisplay({
    required int display,
    required int width,
    required int height,
  }) {
    return start(display: display, width: width, height: height);
  }

  Future<void> stop() async {
    final wasStarted = _started;
    _resetStartState();
    _startRetryAfter = 0;
    _surfaces.clear();
    if (!_disposed) notifyListeners();
    if (!wasStarted || !isSupported) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException catch (e) {
      debugPrint('choshi video stop skipped: ${e.message}');
    } on PlatformException catch (e) {
      debugPrint('choshi video stop failed: ${e.message}');
    }
  }

  void setSharpness(double value) {
    final next = value.clamp(minSharpness, maxSharpness).toDouble();
    if (next == _sharpness) return;
    _sharpness = next;
    _notifyParams();
  }

  void setContrast(double value) {
    final next = value.clamp(minContrast, maxContrast).toDouble();
    if (next == _contrast) return;
    _contrast = next;
    _notifyParams();
  }

  void setBlackLevel(double value) {
    final next = value.clamp(minBlackLevel, maxBlackLevel).toDouble();
    if (next == _blackLevel) return;
    _blackLevel = next;
    _notifyParams();
  }

  void setGamma(double value) {
    final next = value.clamp(minGamma, maxGamma).toDouble();
    if (next == _gamma) return;
    _gamma = next;
    _notifyParams();
  }

  void setSaturation(double value) {
    final next = value.clamp(minSaturation, maxSaturation).toDouble();
    if (next == _saturation) return;
    _saturation = next;
    _notifyParams();
  }

  void resetParams() {
    _sharpness = 0.55;
    _contrast = 1.0;
    _blackLevel = 0.02;
    _gamma = 1.0;
    _saturation = 1.0;
    _notifyParams();
  }

  void _notifyParams() {
    notifyListeners();
    _queueParams();
  }

  /// Coalesce rapid slider updates into one platform message per event loop.
  void _queueParams() {
    if (!_started || !isSupported || _paramFrameQueued) return;
    _paramFrameQueued = true;
    scheduleMicrotask(() {
      _paramFrameQueued = false;
      unawaited(_pushParamsNow());
    });
  }

  Future<void> _pushParamsNow() async {
    if (!_started || !isSupported || _disposed) return;
    try {
      await _channel.invokeMethod<void>('setParams', <String, Object?>{
        'sharpness': _sharpness,
        'contrast': _contrast,
        'blackLevel': _blackLevel,
        'gamma': _gamma,
        'saturation': _saturation,
      });
    } on MissingPluginException {
      _resetStartState();
    } on PlatformException catch (e) {
      debugPrint('choshi video params failed: ${e.message}');
    }
  }

  Future<void> _handleCall(MethodCall call) async {
    if (_disposed) return;
    switch (call.method) {
      case 'onTextureReady':
        if (!_started) return;
        final args = call.arguments;
        if (args is! Map) return;
        final display = (args['display'] as num?)?.toInt() ?? 0;
        final textureId = (args['textureId'] as num?)?.toInt() ?? -1;
        final width = (args['width'] as num?)?.toInt() ?? 0;
        final height = (args['height'] as num?)?.toInt() ?? 0;
        if (textureId < 0 || width <= 0 || height <= 0) return;
        _surfaces[display] = ChoshiVideoSurface(
          display: display,
          textureId: textureId,
          width: width,
          height: height,
        );
        notifyListeners();
        break;
      case 'onPipelineError':
        final args = call.arguments;
        final display =
            args is Map ? (args['display'] as num?)?.toInt() ?? 0 : 0;
        _surfaces.remove(display);
        notifyListeners();
        break;
    }
  }

  void _resetStartState() {
    _started = false;
    _display = null;
    _lastHint = null;
  }

  void _backOffStart() {
    _resetStartState();
    _startRetryAfter = DateTime.now().millisecondsSinceEpoch + 3000;
  }

  @override
  void dispose() {
    _disposed = true;
    _channel.setMethodCallHandler(null);
    unawaited(stop());
    super.dispose();
  }
}
