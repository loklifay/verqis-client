import 'package:pigeon/pigeon.dart';

/// Android alone: the desktop hands a release to its service instead.
@HostApi()
abstract class UpdateHostApi {
  /// Whether the person has let this application install packages. Without it
  /// the system refuses the session before showing anything.
  bool canInstall();

  /// The settings page where that permission is given, for this application.
  void openInstallSettings();

  /// Installs the package at [path] and answers `installed`, `cancelled`,
  /// `blocked`, `conflict`, `incompatible`, `invalid`, `storage` or `failed`.
  /// An installed package usually replaces this process before the answer.
  @async
  String install(String path);
}
