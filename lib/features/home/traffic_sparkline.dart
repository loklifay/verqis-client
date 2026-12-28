import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/byte_rate.dart';
import 'connection_providers.dart';
import 'home_stage.dart';

/// Repaints once a second without the screen.
class TrafficSparkline extends ConsumerWidget {
  const TrafficSparkline({super.key});

  static const double height = 64;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = HomeStage.of(context) != null
        ? TrafficHistory.still(HomeStage.rates)
        : ref.watch(trafficHistoryControllerProvider);

    return SizedBox(
      height: TrafficSparkline.height,
      width: double.infinity,
      child: history.rates.isEmpty
          ? Center(
              child: Text(
                AppLocalizations.of(context).homeNoTraffic,
                style: context.typography.label.copyWith(
                  color: context.colors.textMuted,
                ),
              ),
            )
          : Semantics(
              label: _spoken(history.rates, AppLocalizations.of(context)),
              child: CustomPaint(
                painter: _SparklinePainter(
                  samples: history.rates,
                  peak: history.peak,
                  capacity: TrafficHistoryController.capacity,
                  color: context.colors.accentText,
                  baseline: context.colors.surfaceRaised,
                ),
              ),
            ),
    );
  }
}

/// The scale of the drawing remembers a peak that has left it, so both come
/// from the bars.
String _spoken(List<int> rates, AppLocalizations l10n) =>
    l10n.homeTrafficSpoken(
      formatByteRate(
        rates.fold(0, (sum, rate) => sum + rate) ~/ rates.length,
        l10n,
      ),
      formatByteRate(rates.fold(0, math.max), l10n),
    );

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({
    required this.samples,
    required this.peak,
    required this.capacity,
    required this.color,
    required this.baseline,
  });

  final List<int> samples;
  final int peak;
  final int capacity;
  final Color color;
  final Color baseline;

  @override
  void paint(Canvas canvas, Size size) {
    final barWidth = size.width / capacity;
    final gap = barWidth * 0.3;
    final scale = peak.clamp(1, 1 << 30);

    final baselinePaint = Paint()..color = baseline;
    final barPaint = Paint()..color = color;
    final radius = Radius.circular(barWidth / 4);

    for (var index = 0; index < capacity; index++) {
      final left = index * barWidth;
      final sampleIndex = index - (capacity - samples.length);
      final value = sampleIndex >= 0 ? samples[sampleIndex] : 0;
      final barHeight = value == 0 ? 2.0 : (value / scale) * size.height;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            left,
            size.height - barHeight,
            barWidth - gap,
            barHeight,
          ),
          radius,
        ),
        value == 0 ? baselinePaint : barPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_SparklinePainter oldDelegate) =>
      color != oldDelegate.color ||
      baseline != oldDelegate.baseline ||
      peak != oldDelegate.peak ||
      !listEquals(samples, oldDelegate.samples);
}
