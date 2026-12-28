import 'dart:developer' as developer;
import 'dart:io';

import '../errors.dart';
import 'redaction.dart';

/// `kDebugMode` without Flutter, which the console binary cannot link.
const bool _debugMode =
    !bool.fromEnvironment('dart.vm.product') &&
    !bool.fromEnvironment('dart.vm.profile');

enum LogLevel {
  debug(500),
  info(800),
  warning(900),
  error(1000);

  const LogLevel(this.value);

  final int value;
}

/// The only place the app writes diagnostics: level and destination are decided
/// here, and every message passes through [redactSensitive].
final class AppLogger {
  const AppLogger(this.scope);

  final String scope;

  /// [info] in a release, a log of warnings alone misses the cause.
  static LogLevel minimumLevel = _debugMode ? LogLevel.debug : LogLevel.info;

  /// Off by default: a VPN client's log is a record of where its user went.
  static bool enabled = false;

  /// Nothing is kept past it, though the switch has not been turned off yet.
  static DateTime? enabledUntil;

  /// Mirrors each kept line to stdout, which the Flutter engine routes to
  /// Android logcat even in a release build. The service and the console
  /// binary have their own sinks.
  static bool mirrorToLogcat = Platform.isAndroid;

  void debug(String message) => _emit(LogLevel.debug, message);

  void info(String message) => _emit(LogLevel.info, message);

  void warning(String message, [Object? cause, StackTrace? stackTrace]) =>
      _emit(LogLevel.warning, message, cause, stackTrace);

  void error(String message, [Object? cause, StackTrace? stackTrace]) =>
      _emit(LogLevel.error, message, cause, stackTrace);

  /// Expected failures at [info], unexpected ones at [warning].
  void failure(String message, AppFailure failure, [StackTrace? stackTrace]) {
    if (!failure.expected) _rememberUnexpected(failure);
    _emit(
      failure.expected ? LogLevel.info : LogLevel.warning,
      message,
      failure,
      stackTrace,
    );
  }

  /// Oldest first, in memory only, so no file carries what redaction missed.
  static List<String> get recent => List<String>.unmodifiable(_recent);

  /// Kept even with logging off: a failure kind names no address or host.
  static List<UnexpectedFailure> get unexpected =>
      List<UnexpectedFailure>.unmodifiable(_unexpected);

  /// Keeps counting after [unexpected] has wrapped.
  static int get unexpectedCount => _unexpectedCount;

  /// Clears both, so nothing outlives the switch being turned off.
  static void clearRecent() {
    _recent.clear();
    _unexpected.clear();
    _unexpectedCount = 0;
    rotateLogAliases();
  }

  static const int _recentLimit = 500;

  static const int _unexpectedLimit = 50;

  static final List<String> _recent = <String>[];

  static final List<UnexpectedFailure> _unexpected = <UnexpectedFailure>[];

  static int _unexpectedCount = 0;

  void _emit(
    LogLevel level,
    String message, [
    Object? cause,
    StackTrace? stackTrace,
  ]) {
    if (!enabled || level.value < minimumLevel.value) return;
    if (enabledUntil case final until? when !DateTime.now().isBefore(until)) {
      return;
    }
    final redacted = redactSensitive(message);
    final line = _remember(level, redacted, cause);
    developer.log(
      redacted,
      name: scope,
      level: level.value,
      error: cause == null ? null : redactSensitive(cause.toString()),
      stackTrace: stackTrace,
    );
    if (mirrorToLogcat) {
      try {
        stdout.writeln(line);
      } catch (_) {
        // The sink we would report a failure to is the one that just failed.
      }
    }
  }

  void _rememberUnexpected(AppFailure failure) {
    _unexpectedCount++;
    if (_unexpected.length == _unexpectedLimit) _unexpected.removeAt(0);
    _unexpected.add((
      at: DateTime.now(),
      scope: scope,
      failure: redactSensitive(failure.toString()),
    ));
  }

  String _remember(LogLevel level, String message, Object? cause) {
    final line = StringBuffer(
      '${_stamp(DateTime.now())} [${level.name}] $scope: $message',
    );
    if (cause != null) line.write(' — ${redactSensitive(cause.toString())}');
    final text = line.toString();
    if (_recent.length == _recentLimit) _recent.removeAt(0);
    _recent.add(text);
    return text;
  }
}

/// The service's own stamp, UTC to the millisecond, so the two logs interleave.
String _stamp(DateTime moment) {
  final utc = moment.toUtc();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
      '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}.'
      '${utc.millisecond.toString().padLeft(3, '0')}';
}

typedef UnexpectedFailure = ({DateTime at, String scope, String failure});
