import 'package:verqis_client/data/platform/qr_scanner.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Stands in for the camera: the test decides which codes the screen sees.
final class FakeQrScanner implements QrScanner {
  QrCodeHandler? _onCode;

  /// True while the camera is pretending it could not open.
  final ValueNotifier<bool> failed = ValueNotifier<bool>(false);

  @override
  final ValueNotifier<bool?> torchOn = ValueNotifier<bool?>(null);

  /// How many times the screen asked for another attempt.
  int retries = 0;

  void scan(String code) => _onCode?.call(code);

  @override
  Future<void> toggleTorch() async {
    final bool? on = torchOn.value;
    if (on != null) torchOn.value = !on;
  }

  @override
  Widget preview({
    required QrCodeHandler onCode,
    required QrCameraErrorBuilder onCameraError,
  }) {
    _onCode = onCode;
    return _FakePreview(
      failed: failed,
      onCameraError: onCameraError,
      onRetry: () {
        retries++;
        failed.value = false;
      },
    );
  }
}

class _FakePreview extends StatelessWidget {
  const _FakePreview({
    required this.failed,
    required this.onCameraError,
    required this.onRetry,
  });

  final ValueListenable<bool> failed;
  final QrCameraErrorBuilder onCameraError;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: failed,
    builder: (context, isFailed, child) =>
        isFailed ? onCameraError(context, onRetry) : const SizedBox.expand(),
  );
}
