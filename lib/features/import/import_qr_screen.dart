import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/config/config_import.dart';
import '../../data/config/qr_chunks.dart';
import '../../data/platform/haptics.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/platform/qr_scanner.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_screen.dart';
import '../settings/settings_providers.dart';
import '../../shared/widgets/message_kind.dart';
import 'import_actions.dart';

/// A series arrives in pieces that may come in any order and repeat.
class ImportQrScreen extends ConsumerStatefulWidget {
  const ImportQrScreen({super.key});

  @override
  ConsumerState<ImportQrScreen> createState() => _ImportQrScreenState();
}

class _ImportQrScreenState extends ConsumerState<ImportQrScreen> {
  final QrChunkCollector _collector = QrChunkCollector();

  String? _error;
  bool _handled = false;

  /// Read again at frame rate, so a subscription would be fetched each time.
  String? _refused;

  /// The camera reports a failure from inside its preview. The window and the
  /// light hide while it stands.
  final ValueNotifier<bool> _cameraDown = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _cameraDown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final preview = ref
        .watch(qrScannerProvider)
        .preview(onCode: _onCode, onCameraError: _cameraError);

    return AppScreen(
      title: l10n.screenImportQr,
      scrollable: false,
      child: preview == null
          ? _NoPictureState(
              kind: AppMessageKind.info,
              title: l10n.importQrUnavailableTitle,
              message: l10n.importQrUnavailableMessage,
            )
          : ValueListenableBuilder<bool>(
              valueListenable: _cameraDown,
              builder: (context, down, camera) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: context.radii.lgAll,
                      child: Stack(
                        children: [
                          Positioned.fill(child: preview),
                          if (!down) ...[
                            const Positioned.fill(child: _ScanWindow()),
                            PositionedDirectional(
                              end: context.spacing.lg,
                              bottom: context.spacing.lg,
                              child: const _TorchButton(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (_error != null ||
                      (!down && _collector.totalChunks > 1)) ...[
                    SizedBox(height: context.spacing.md),
                    _Status(collector: _collector, error: _error),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _cameraError(BuildContext context, VoidCallback retry) {
    final l10n = AppLocalizations.of(context);
    return _CameraDown(
      onDown: (down) {
        if (mounted) _cameraDown.value = down;
      },
      child: ColoredBox(
        color: context.colors.background,
        child: _NoPictureState(
          kind: AppMessageKind.warning,
          title: l10n.importQrCameraTitle,
          message: l10n.importQrCameraMessage,
          retry: retry,
        ),
      ),
    );
  }

  /// Rebuilds only on a new chunk: the same one comes back at frame rate.
  void _onCode(String code) {
    if (_handled || code == _refused) return;

    final int received = _collector.receivedChunks;
    final int total = _collector.totalChunks;
    final assembled = _collector.add(code);
    if (assembled != null) {
      _haptic(AppHaptic.press);
      _finish(importConfigFromBytes(assembled));
      return;
    }
    if (_collector.isEmpty) {
      _haptic(AppHaptic.press);
      unawaited(_open(code));
      return;
    }
    if (_collector.receivedChunks == received &&
        _collector.totalChunks == total &&
        _error == null) {
      return;
    }
    _haptic(AppHaptic.selection);
    setState(() => _error = null);
  }

  void _haptic(AppHaptic haptic) =>
      ref.read(hapticsControllerProvider.notifier).play(haptic);

  /// The camera keeps reading while it opens, so those frames are dropped.
  Future<void> _open(String code) async {
    final l10n = AppLocalizations.of(context);
    _handled = true;
    final opened = await openImportedText(
      context,
      ref,
      code,
      replace: true,
      refused: (failure) => _error = failure.localized(l10n),
    );
    if (opened || !mounted) return;
    _collector.reset();
    setState(() {
      _handled = false;
      _refused = code;
    });
  }

  void _finish(Result<ImportedConfig> result) {
    final l10n = AppLocalizations.of(context);
    switch (result) {
      case Success(:final value):
        _handled = true;
        context.pushReplacement(AppRoutes.importPreview, extra: value);
      case Failure(:final failure):
        _collector.reset();
        setState(() => _error = failure.localized(l10n));
    }
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.collector, required this.error});

  final QrChunkCollector collector;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final message = error;
    if (message != null) {
      return AppBanner(kind: AppMessageKind.error, message: message);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppStatusLine(
          text: l10n.importQrProgress(
            collector.receivedChunks,
            collector.totalChunks,
          ),
        ),
        SizedBox(height: context.spacing.sm),
        _ChunkGrid(collector: collector),
      ],
    );
  }
}

class _ChunkGrid extends StatelessWidget {
  const _ChunkGrid({required this.collector});

  static const double _cell = 12;

  final QrChunkCollector collector;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ExcludeSemantics(
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: context.spacing.xs,
        runSpacing: context.spacing.xs,
        children: [
          for (var index = 0; index < collector.totalChunks; index++)
            DecoratedBox(
              decoration: BoxDecoration(
                color: collector.holds(index)
                    ? colors.accent
                    : colors.surfaceSunken,
                borderRadius: BorderRadius.circular(context.radii.sm),
              ),
              child: const SizedBox.square(dimension: _cell),
            ),
        ],
      ),
    );
  }
}

/// Where to aim, the whole frame is read. White: a light-palette colour would
/// vanish on a dark scene.
class _ScanWindow extends StatelessWidget {
  const _ScanWindow();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(
      painter: _ScanWindowPainter(
        scrim: context.colors.scrim,
        radius: context.radii.md,
      ),
    ),
  );
}

class _ScanWindowPainter extends CustomPainter {
  const _ScanWindowPainter({required this.scrim, required this.radius});

  static const double _sideFraction = 0.7;
  static const double _cornerFraction = 0.12;
  static const Color _mark = Color(0xFFFFFFFF);

  final Color scrim;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final double side = math.min(size.width, size.height) * _sideFraction;
    final RRect window = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: size.center(Offset.zero),
        width: side,
        height: side,
      ),
      Radius.circular(radius),
    );

    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        Path()..addRRect(window),
      ),
      Paint()..color = scrim,
    );

    final double corner = side * _cornerFraction;
    final Paint mark = Paint()
      ..color = _mark
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final Rect box = window.outerRect;
    for (final (Offset origin, double dx, double dy)
        in <(Offset, double, double)>[
          (box.topLeft, 1, 1),
          (box.topRight, -1, 1),
          (box.bottomRight, -1, -1),
          (box.bottomLeft, 1, -1),
        ]) {
      canvas.drawPath(
        Path()
          ..moveTo(origin.dx + dx * corner, origin.dy)
          ..lineTo(origin.dx + dx * radius, origin.dy)
          ..arcToPoint(
            Offset(origin.dx, origin.dy + dy * radius),
            radius: Radius.circular(radius),
            clockwise: dx * dy < 0,
          )
          ..lineTo(origin.dx, origin.dy + dy * corner),
        mark,
      );
    }
  }

  @override
  bool shouldRepaint(_ScanWindowPainter oldDelegate) =>
      oldDelegate.scrim != scrim || oldDelegate.radius != radius;
}

class _TorchButton extends ConsumerWidget {
  const _TorchButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final QrScanner scanner = ref.watch(qrScannerProvider);

    return ValueListenableBuilder<bool?>(
      valueListenable: scanner.torchOn,
      builder: (context, on, child) {
        if (on == null) return const SizedBox.shrink();
        return AppSquareButton(
          icon: on ? AppIcons.torchOff : AppIcons.torchOn,
          label: on ? l10n.importQrTorchOff : l10n.importQrTorchOn,
          onPressed: () => unawaited(scanner.toggleTorch()),
        );
      },
    );
  }
}

/// Tells [onDown] while the camera's failure stands in its preview.
class _CameraDown extends StatefulWidget {
  const _CameraDown({required this.onDown, required this.child});

  final ValueChanged<bool> onDown;
  final Widget child;

  @override
  State<_CameraDown> createState() => _CameraDownState();
}

class _CameraDownState extends State<_CameraDown> {
  @override
  void initState() {
    super.initState();
    _mark(down: true);
  }

  @override
  void dispose() {
    _mark(down: false);
    super.dispose();
  }

  /// After the frame: the screen around the preview is being built with it.
  void _mark({required bool down}) {
    final onDown = widget.onDown;
    WidgetsBinding.instance.addPostFrameCallback((_) => onDown(down));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _NoPictureState extends ConsumerWidget {
  const _NoPictureState({
    required this.kind,
    required this.title,
    required this.message,
    this.retry,
  });

  final AppMessageKind kind;
  final String title;
  final String message;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final VoidCallback? onRetry = retry;
    void pick() => unawaited(importFromPicture(context, ref));

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppBanner(
            kind: kind,
            title: title,
            message: message,
            action: AppButton(
              label: onRetry == null
                  ? l10n.importQrPicture
                  : l10n.importQrRetry,
              icon: onRetry == null ? AppIcons.picture : null,
              onPressed: onRetry ?? pick,
            ),
          ),
          if (onRetry != null) ...[
            SizedBox(height: context.spacing.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppButton(
                variant: AppButtonVariant.text,
                icon: AppIcons.picture,
                label: l10n.importQrPicture,
                onPressed: pick,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
