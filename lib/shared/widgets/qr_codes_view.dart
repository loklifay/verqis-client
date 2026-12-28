import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr/qr.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/platform_providers.dart';
import '../../features/settings/privacy_providers.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'app_screen.dart';
import 'private_cover.dart';

/// Cycles a series on its own: a user holding a phone in one hand cannot
/// advance it. A tap pauses it for a camera that missed one piece.
class QrCodesView extends ConsumerStatefulWidget {
  const QrCodesView({required this.codes, super.key});

  final List<String> codes;

  @override
  ConsumerState<QrCodesView> createState() => _QrCodesViewState();
}

class _QrCodesViewState extends ConsumerState<QrCodesView> {
  static const Duration _step = Duration(milliseconds: 900);

  /// Null when [QrCodesView.codes] holds a text no code fits.
  List<_Code>? _codes;
  Timer? _timer;
  int _index = 0;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    _draw();
  }

  @override
  void didUpdateWidget(QrCodesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(widget.codes, oldWidget.codes)) _draw();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _draw() {
    _index = 0;
    _paused = false;
    try {
      _codes = widget.codes.isEmpty
          ? null
          : widget.codes.map(_Code.new).toList();
    } on InputTooLongException {
      _codes = null;
    }
    _restart();
  }

  void _restart() {
    _timer?.cancel();
    if (_paused || widget.codes.length < 2) return;
    _timer = Timer.periodic(_step, (_) {
      if (!mounted) return;
      setState(() => _index = (_index + 1) % widget.codes.length);
    });
  }

  void _togglePause() {
    setState(() => _paused = !_paused);
    _restart();
  }

  void _stepBy(int delta) {
    final int count = widget.codes.length;
    setState(() {
      _paused = true;
      _index = (_index + delta + count) % count;
    });
    _restart();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final List<_Code>? codes = _codes;

    if (codes == null) {
      return Text(
        l10n.shareQrTooLong,
        style: context.typography.body.copyWith(color: colors.textMuted),
      );
    }

    final bool series = codes.length > 1;
    final TextDirection direction = Directionality.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Black on white whatever the theme: a camera reads it.
        PrivateCover(
          category: PrivacyCategory.links,
          child: _BrightWhileShown(
            child: GestureDetector(
              onTap: series ? _togglePause : null,
              onHorizontalDragEnd: series
                  ? (details) {
                      final double velocity = details.primaryVelocity ?? 0;
                      if (velocity == 0) return;
                      final bool towardsStart =
                          (velocity > 0) == (direction == TextDirection.ltr);
                      _stepBy(towardsStart ? -1 : 1);
                    }
                  : null,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFFFF),
                  borderRadius: context.radii.mdAll,
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) => _QrPicture(
                    image: codes[_index].image,
                    frameModules: _frameModules(codes),
                    maxSide: constraints.maxWidth,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (series) ...[
          SizedBox(height: spacing.sm),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIconButton(
                icon: AppIcons.previousOf(direction),
                tooltip: l10n.shareQrPrevious,
                onPressed: () => _stepBy(-1),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: spacing.sm),
                child: Text(
                  l10n.shareQrPart(_index + 1, codes.length),
                  style: context.typography.label.copyWith(
                    color: colors.textMuted,
                  ),
                ),
              ),
              AppIconButton(
                icon: _paused ? AppIcons.resume : AppIcons.pause,
                tooltip: _paused ? l10n.shareQrResume : l10n.shareQrPause,
                onPressed: _togglePause,
              ),
              AppIconButton(
                icon: AppIcons.forwardOf(direction),
                tooltip: l10n.shareQrNext,
                onPressed: () => _stepBy(1),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// A covered code is still built, and lighting the screen for it would draw
/// the eye to what the cover hides.
class _BrightWhileShown extends ConsumerStatefulWidget {
  const _BrightWhileShown({required this.child});

  final Widget child;

  @override
  ConsumerState<_BrightWhileShown> createState() => _BrightWhileShownState();
}

class _BrightWhileShownState extends ConsumerState<_BrightWhileShown> {
  void Function()? _release;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (PrivateCover.showsChildOf(context)) {
      _release ??= ref.read(brightScreenProvider).hold();
    } else {
      _release?.call();
      _release = null;
    }
  }

  @override
  void dispose() {
    _release?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// One code of a series: its size is known at once, its modules are laid out
/// when it is first shown.
final class _Code {
  /// At the lowest correction level: an 811-character chunk of `qr_chunks.dart`
  /// fits level L in 97 modules, and M only adds versions.
  _Code(String data)
    : _code = QrCode(
        payload: QrPayload.fromString(data),
        errorCorrectLevel: QrErrorCorrectLevel.low,
      );

  final QrCode _code;

  int get moduleCount => _code.moduleCount;

  late final QrImage image = QrImage(_code);
}

/// The densest code of a series sets the frame for every one of them, so the
/// picture does not jump in size as the series cycles.
int _frameModules(List<_Code> codes) =>
    codes.map((code) => code.moduleCount).reduce(math.max);

/// A module is a whole number of device pixels: fractional ones come out as
/// columns of uneven width that a camera reads as noise.
class _QrPicture extends StatelessWidget {
  const _QrPicture({
    required this.image,
    required this.frameModules,
    required this.maxSide,
  });

  /// A small code is drawn this wide, a denser one grows by [_module] a module
  /// as far as the width allows.
  static const double _minSide = 320;

  /// About what a phone camera resolves off another phone's screen.
  static const double _module = 4;

  /// What the specification asks of the margin around a code.
  static const int _quietZone = 4;

  final QrImage image;
  final int frameModules;
  final double maxSide;

  @override
  Widget build(BuildContext context) {
    final double pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final int frameCells = frameModules + _quietZone * 2;
    final double side = math.min(
      maxSide,
      math.max(_minSide, _module * frameCells),
    );
    final double frame =
        math.max(1, side * pixelRatio ~/ frameCells) * frameCells / pixelRatio;
    final int cells = image.moduleCount + _quietZone * 2;
    final double module = math.max(1, frame * pixelRatio ~/ cells) / pixelRatio;
    return SizedBox.square(
      dimension: frame,
      child: Center(
        child: CustomPaint(
          size: Size.square(module * cells),
          painter: _QrPainter(image, module: module),
        ),
      ),
    );
  }
}

/// One path for every dark module, so neighbours share an edge rather than a
/// seam.
class _QrPainter extends CustomPainter {
  const _QrPainter(this.image, {required this.module});

  final QrImage image;
  final double module;

  @override
  void paint(Canvas canvas, Size size) {
    const int margin = _QrPicture._quietZone;
    final path = Path();
    for (var row = 0; row < image.moduleCount; row++) {
      for (var column = 0; column < image.moduleCount; column++) {
        if (!image.isDark(row, column)) continue;
        path.addRect(
          Rect.fromLTWH(
            (column + margin) * module,
            (row + margin) * module,
            module,
            module,
          ),
        );
      }
    }
    canvas.drawPath(path, Paint()..color = const Color(0xFF000000));
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.module != module;
}
