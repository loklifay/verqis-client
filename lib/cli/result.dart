import 'package:meta/meta.dart';

/// Lines for a person, [data] for `--json`, from the same run.
@immutable
final class CliResult {
  const CliResult({
    this.code = CliExit.ok,
    this.lines = const [],
    this.data = const {},
  });

  factory CliResult.failure(String message, {int code = CliExit.failed}) =>
      CliResult(
        code: code,
        lines: [message],
        data: <String, Object?>{'error': message},
      );

  final int code;
  final List<String> lines;
  final Map<String, Object?> data;
}

/// 3 means «not found», never «it failed».
abstract final class CliExit {
  static const int ok = 0;
  static const int failed = 1;
  static const int usage = 2;
  static const int notFound = 3;
}
