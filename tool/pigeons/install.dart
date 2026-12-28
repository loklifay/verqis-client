import 'package:pigeon/pigeon.dart';

/// Android alone: elsewhere a running socket is not taken from under the
/// process, and there is nothing to hold on to.
@HostApi()
abstract class InstallHostApi {
  void show(String title, String text, int step, int steps);

  void failed(String title, String text);

  void stop();
}
