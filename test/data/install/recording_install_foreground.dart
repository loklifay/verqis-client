import 'package:verqis_client/data/install/install_foreground.dart';

/// Stands in for the Android foreground service and records what it was asked.
final class RecordingInstallForeground implements InstallForeground {
  final List<({int step, int steps})> shown = <({int step, int steps})>[];

  bool held = false;
  String? failedWith;

  /// [show] answers only once this does, as the platform takes its time.
  Future<void>? answering;

  @override
  Future<void> show({
    required String title,
    required String text,
    required int step,
    required int steps,
  }) async {
    held = true;
    shown.add((step: step, steps: steps));
    await answering;
  }

  @override
  Future<void> failed({required String title, required String text}) async {
    held = false;
    failedWith = text;
  }

  @override
  Future<void> stop() async => held = false;
}
