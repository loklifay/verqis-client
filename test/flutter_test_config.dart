import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/desktop/service_socket.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/l10n/app_localizations_en.dart';
import 'package:verqis_client/l10n/string_tables.dart';

/// `--timeout` does not reach `testWidgets`, which waits ten minutes by default.
const Duration _widgetTestBound = Duration(seconds: 90);

void _boundWidgetTests() {
  final binding = AutomatedTestWidgetsFlutterBinding.ensureInitialized()
    ..defaultTestTimeout = const Timeout(_widgetTestBound);
  if (HttpOverrides.current case final refusing?) {
    HttpOverrides.global = _RefusingInWidgetTests(binding, refusing);
  }
}

/// The client of `flutter_test` answers 400 to everything, and a plain test
/// talks to its own server on loopback.
final class _RefusingInWidgetTests extends HttpOverrides {
  _RefusingInWidgetTests(this._binding, this._refusing);

  final TestWidgetsFlutterBinding _binding;
  final HttpOverrides _refusing;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _binding.inTest
      ? _refusing.createHttpClient(context)
      : super.createHttpClient(context);
}

/// A test that builds the real service client would otherwise reach the
/// service installed on this machine, and a wide run fills its client slots.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  _boundWidgetTests();
  // A tap that misses otherwise only warns, and the test goes on without it.
  WidgetController.hitTestWarningShouldBeFatal = true;
  LineServiceSocket.pipeInUse = '${LineServiceSocket.pipePath}-test-$pid';
  LineServiceSocket.unixPathInUse =
      '${Directory.systemTemp.path}/verqis-test-$pid.sock';
  // Read from disk, so a test can look a locale up without pumping a frame.
  for (final locale in AppLocalizations.supportedLocales) {
    final asset = File(stringTableAsset(locale.languageCode));
    if (!asset.existsSync()) continue;
    storeStringTable(
      locale.languageCode,
      asset.readAsStringSync(),
      like: englishMessages,
    );
  }
  await testMain();
}
