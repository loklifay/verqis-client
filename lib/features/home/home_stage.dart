import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../domain/connection/connection_state.dart';

/// The home screen played for placing the connect button: it shows [connected]
/// at [offset] with sample traffic, and the live session's notices stay out.
class HomeStage extends InheritedWidget {
  const HomeStage({
    required this.connected,
    required this.offset,
    required this.onFreeRoom,
    required super.child,
    super.key,
  });

  final bool connected;

  /// In percent, as the offset settings hold it.
  final int offset;

  /// The height the ring's column leaves free, at each layout: a drag of that
  /// many pixels spans half the range.
  final ValueSetter<double> onFreeRoom;

  ConnectionStatus get status =>
      connected ? ConnectionStatus.connected : ConnectionStatus.disconnected;

  static const TunnelStatistics statistics = TunnelStatistics(
    receivedBytes: 486 * 1024 * 1024,
    sentBytes: 37 * 1024 * 1024,
    receivedBytesPerSecond: 1400 * 1024,
    sentBytesPerSecond: 160 * 1024,
  );

  static const Duration elapsed = Duration(minutes: 14, seconds: 22);

  /// A made-up minute of received bytes per second for the chart.
  static final List<int> rates = List.unmodifiable([
    for (var second = 0; second < 60; second++)
      (900000 + 500000 * math.sin(second / 4) + 250000 * math.sin(second * 1.7))
          .round(),
  ]);

  static HomeStage? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HomeStage>();

  @override
  bool updateShouldNotify(HomeStage oldWidget) =>
      connected != oldWidget.connected ||
      offset != oldWidget.offset ||
      onFreeRoom != oldWidget.onFreeRoom;
}
