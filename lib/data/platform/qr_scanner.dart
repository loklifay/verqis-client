import 'dart:async';
import 'dart:isolate';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../core/logging/app_logger.dart';
import 'qr_decode.dart';

const AppLogger _logger = AppLogger('qr');

typedef QrCodeHandler = void Function(String code);

typedef QrCameraErrorBuilder = Widget Function(
  BuildContext context,
  VoidCallback retry,
);

abstract interface class QrScanner {
  /// Null where there is no camera preview.
  Widget? preview({
    required QrCodeHandler onCode,
    required QrCameraErrorBuilder onCameraError,
  });

  /// Null while no camera runs, or on one with no light.
  ValueListenable<bool?> get torchOn;

  Future<void> toggleTorch();
}

final class CameraQrScanner implements QrScanner {
  CameraQrScanner();

  final ValueNotifier<bool?> _torchOn = ValueNotifier<bool?>(null);

  CameraController? _controller;

  @override
  ValueListenable<bool?> get torchOn => _torchOn;

  @override
  Widget preview({
    required QrCodeHandler onCode,
    required QrCameraErrorBuilder onCameraError,
  }) => _CameraScanner(
    scanner: this,
    onCode: onCode,
    onCameraError: onCameraError,
  );

  @override
  Future<void> toggleTorch() async {
    final CameraController? controller = _controller;
    final bool? on = _torchOn.value;
    if (controller == null || on == null) return;

    try {
      await controller.setFlashMode(on ? FlashMode.off : FlashMode.torch);
      _torchOn.value = !on;
    } on CameraException catch (error, stackTrace) {
      _logger.warning('The camera light refused to switch', error, stackTrace);
      _torchOn.value = null;
    }
  }

  void dispose() => _torchOn.dispose();

  void _attach(CameraController controller) {
    _controller = controller;
    _torchOn.value = false;
  }

  void _detach() {
    _controller = null;
    _torchOn.value = null;
  }
}

final class NoQrScanner implements QrScanner {
  const NoQrScanner();

  @override
  Widget? preview({
    required QrCodeHandler onCode,
    required QrCameraErrorBuilder onCameraError,
  }) => null;

  @override
  ValueListenable<bool?> get torchOn => const _NoTorch();

  @override
  Future<void> toggleTorch() async {}
}

final class _NoTorch implements ValueListenable<bool?> {
  const _NoTorch();

  @override
  bool? get value => null;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class _CameraScanner extends StatefulWidget {
  const _CameraScanner({
    required this.scanner,
    required this.onCode,
    required this.onCameraError,
  });

  final CameraQrScanner scanner;
  final QrCodeHandler onCode;
  final QrCameraErrorBuilder onCameraError;

  @override
  State<_CameraScanner> createState() => _CameraScannerState();
}

class _CameraScannerState extends State<_CameraScanner>
    with WidgetsBindingObserver {
  static const Duration _focusRingLife = Duration(milliseconds: 900);

  final DecodeWorker _worker = DecodeWorker();

  CameraController? _controller;
  Offset? _focusPoint;
  Timer? _focusRing;
  double _zoom = 1;
  double _zoomWhenPinchStarted = 1;
  double _minZoom = 1;
  double _maxZoom = 1;
  bool _opening = false;
  bool _decoding = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusRing?.cancel();
    _worker.dispose();
    final CameraController? controller = _controller;
    _controller = null;
    widget.scanner._detach();
    if (controller != null) unawaited(_release(controller));
    super.dispose();
  }

  /// The system takes the camera back when the app leaves the screen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_open());
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _pause();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.onCameraError(context, _retry);

    final CameraController? controller = _controller;
    return ColoredBox(
      color: const Color(0xFF000000),
      child: controller == null || !controller.value.isInitialized
          ? const SizedBox.expand()
          : Center(
              // On the preview itself, so positions match the camera's own.
              child: Builder(
                builder: (context) => GestureDetector(
                  onTapUp: (details) =>
                      _focusAt(context.size, details.localPosition),
                  onScaleStart: (_) => _zoomWhenPinchStarted = _zoom,
                  onScaleUpdate: _pinch,
                  child: Stack(
                    children: [
                      CameraPreview(controller),
                      if (_focusPoint case final point?)
                        Positioned(
                          left: point.dx - _FocusRing.radius,
                          top: point.dy - _FocusRing.radius,
                          child: const _FocusRing(),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Future<void> _open() async {
    if (_controller != null || _opening) return;
    _opening = true;
    try {
      final List<CameraDescription> cameras = await availableCameras();
      if (cameras.isEmpty) {
        _logger.warning('The device reports no camera');
        if (mounted) setState(() => _failed = true);
        return;
      }
      final CameraDescription camera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      // 1080p keeps ~3 px per module for distant or dense codes, 720p does not.
      final controller = CameraController(
        camera,
        ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      await controller.startImageStream(_onFrame);
      widget.scanner._attach(controller);
      _zoom = await controller.getMinZoomLevel();
      _minZoom = _zoom;
      _maxZoom = await controller.getMaxZoomLevel();
      setState(() {
        _controller = controller;
        _failed = false;
      });
    } on CameraException catch (error, stackTrace) {
      _logger.warning('The camera did not open', error, stackTrace);
      if (mounted) setState(() => _failed = true);
    } finally {
      _opening = false;
    }
  }

  void _pause() {
    final CameraController? controller = _controller;
    if (controller == null) return;
    widget.scanner._detach();
    _focusRing?.cancel();
    setState(() {
      _controller = null;
      _focusPoint = null;
    });
    unawaited(_release(controller));
  }

  void _retry() {
    setState(() => _failed = false);
    unawaited(_open());
  }

  /// Also meters there: a code in a shop window is lit unlike the wall.
  Future<void> _focusAt(Size? size, Offset position) async {
    final CameraController? controller = _controller;
    if (controller == null || size == null || size.isEmpty) return;

    _focusRing?.cancel();
    setState(() => _focusPoint = position);
    _focusRing = Timer(_focusRingLife, () {
      if (mounted) setState(() => _focusPoint = null);
    });

    final point = Offset(
      (position.dx / size.width).clamp(0, 1),
      (position.dy / size.height).clamp(0, 1),
    );
    try {
      await controller.setFocusPoint(point);
      await controller.setExposurePoint(point);
    } on CameraException catch (error, stackTrace) {
      _logger.warning('The camera refused a focus point', error, stackTrace);
    }
  }

  void _pinch(ScaleUpdateDetails details) {
    if (details.pointerCount < 2) return;
    final double zoom = (_zoomWhenPinchStarted * details.scale).clamp(
      _minZoom,
      _maxZoom,
    );
    if ((zoom - _zoom).abs() < 0.01) return;
    _zoom = zoom;
    unawaited(_applyZoom(zoom));
  }

  Future<void> _applyZoom(double zoom) async {
    try {
      await _controller?.setZoomLevel(zoom);
    } on CameraException catch (error, stackTrace) {
      _logger.warning('The camera refused a zoom level', error, stackTrace);
    }
  }

  Future<void> _release(CameraController controller) async {
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } on CameraException catch (error, stackTrace) {
      _logger.warning('The image stream did not stop', error, stackTrace);
    }
    await controller.dispose();
  }

  /// Frames arriving during a decode are dropped: only the newest is worth it.
  void _onFrame(CameraImage image) {
    if (_decoding || !mounted) return;
    final Plane plane = image.planes.first;
    _decoding = true;
    unawaited(
      _decode(
        LuminanceFrame(
          bytes: plane.bytes,
          width: image.width,
          height: image.height,
          rowStride: plane.bytesPerRow,
        ),
      ),
    );
  }

  Future<void> _decode(LuminanceFrame frame) async {
    try {
      final List<String> codes = await _worker.decode(frame);
      for (final code in codes) {
        if (!mounted) return;
        widget.onCode(code);
      }
    } catch (error, stackTrace) {
      _logger.warning('A camera frame did not decode', error, stackTrace);
    } finally {
      _decoding = false;
    }
  }
}

/// One isolate for the whole session: spawning one per frame costs more than
/// reading the frame.
@visibleForTesting
final class DecodeWorker {
  DecodeWorker({this.spawn = spawnDecoder});

  final Future<Isolate> Function(SendPort replies) spawn;

  static Future<Isolate> spawnDecoder(SendPort replies) =>
      Isolate.spawn(_serve, replies, debugName: 'qr-decode');

  Future<SendPort?>? _requests;
  Isolate? _isolate;
  ReceivePort? _replies;
  Completer<SendPort?>? _starting;
  Completer<List<String>>? _pending;
  bool _disposed = false;

  Future<List<String>> decode(LuminanceFrame frame) async {
    if (_disposed) return const [];
    final Future<SendPort?> requests = _requests ??= _start();
    final SendPort? port;
    try {
      port = await requests;
    } on Object {
      _requests = null;
      rethrow;
    }
    if (port == null) return const [];
    final pending = _pending = Completer<List<String>>();
    port.send(frame);
    return pending.future;
  }

  /// An isolate still being spawned is killed once it is there.
  void dispose() {
    _disposed = true;
    _isolate?.kill(priority: Isolate.immediate);
    _replies?.close();
    if (_starting case final starting? when !starting.isCompleted) {
      starting.complete(null);
    }
    _pending?.complete(const []);
    _pending = null;
  }

  Future<SendPort?> _start() async {
    final replies = _replies = ReceivePort();
    final port = _starting = Completer<SendPort?>();
    replies.listen((message) {
      switch (message) {
        case final SendPort requests when !port.isCompleted:
          port.complete(requests);
        case final List<String> codes:
          _pending?.complete(codes);
          _pending = null;
        case final _DecodeFailure failure:
          _pending?.completeError(failure);
          _pending = null;
      }
    });
    final isolate = await spawn(replies.sendPort);
    if (_disposed) {
      isolate.kill(priority: Isolate.immediate);
      return null;
    }
    _isolate = isolate;
    return port.future;
  }

  static void _serve(SendPort replies) {
    final requests = ReceivePort();
    replies.send(requests.sendPort);
    requests.listen((message) {
      if (message is! LuminanceFrame) return;
      try {
        replies.send(decodeQrCodes(message));
      } on Object catch (error) {
        replies.send(_DecodeFailure('$error'));
      }
    });
  }
}

final class _DecodeFailure implements Exception {
  const _DecodeFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

class _FocusRing extends StatelessWidget {
  const _FocusRing();

  static const double radius = 32;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      width: radius * 2,
      height: radius * 2,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xCCFFFFFF), width: 2),
      ),
    ),
  );
}
