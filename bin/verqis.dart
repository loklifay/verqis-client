import 'dart:io';

import 'package:verqis_client/cli/runner.dart';

/// The application without its window. Everything it does lives in `lib/cli/`,
/// so the same code can be run from a test.
Future<void> main(List<String> arguments) async {
  exit(await runCli(arguments));
}
