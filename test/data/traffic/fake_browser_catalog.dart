import 'package:verqis_client/data/traffic/browser_catalog.dart';

/// The browsers as a value the test sets, so no screen reads the host's own.
final class FakeBrowserCatalog implements BrowserCatalog {
  FakeBrowserCatalog({this.apps = const <String>[]});

  /// Null for a system that would not say.
  List<String>? apps;

  /// What an answer waits for.
  Future<void>? heldBy;

  @override
  Future<Browsers?> browsers() async {
    if (heldBy case final held?) await held;
    return switch (apps) {
      final apps? => Browsers(apps),
      null => null,
    };
  }
}
