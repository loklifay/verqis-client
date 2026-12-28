import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/settings/start_record_codec.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/start_guard.dart';
import '../servers/servers_providers.dart';
import '../settings/settings_providers.dart';
import 'connection_fallback_providers.dart';
import 'connection_providers.dart';
import '../../data/settings/preference_writes.dart';

part 'start_guard_providers.g.dart';

const String startRecordKey = 'app.startRecord';

const Set<String> startGuardPreferenceKeys = <String>{startRecordKey};

/// How long a tunnel must stay up for its raise to count as survived.
const Duration startSurvival = Duration(seconds: 15);

const AppLogger _logger = AppLogger('start');

/// Keeps the automatic connection from taking the same engine down at every
/// start of the application.
@Riverpod(keepAlive: true)
class StartGuardController extends _$StartGuardController {
  Timer? _survival;
  Future<void>? _recovery;

  /// Whether this process began the raise on record. A leftover one is settled
  /// by [recover] alone, or the `disconnected` at start would drop it.
  bool _raisingHere = false;

  @override
  StartRecord build() {
    ref.listen<ConnectionStatus>(
      connectionStateControllerProvider,
      (_, next) => _onStatus(next),
    );
    ref.listen(connectionFallbackControllerProvider, (_, _) => _endLater());
    ref.listen<AppFailure?>(tunnelFailureControllerProvider, (_, next) {
      if (next != null) _onFailure(next);
    });
    ref.onDispose(_cancelSurvival);
    return decodeStartRecord(
      ref.watch(sharedPreferencesProvider).getString(startRecordKey),
    );
  }

  /// Settles the previous run's raise, once per process, before auto-connect.
  Future<void> recover() => _recovery ??= _recover();

  Future<void> _recover() async {
    final since = state.raisingSince;
    if (since == null || _raisingHere) return;
    var exits = const <ProcessExit>[];
    try {
      exits = await ref.read(systemChannelProvider).processExits(since: since);
    } on PlatformFailure catch (failure) {
      _logger.failure('How the last run ended is unknown', failure);
    }
    if (_raisingHere || state.raisingSince != since) return;
    final settled = settleLeftover(state, exits);
    if (settled.failures > state.failures) {
      _logger.warning(
        'The last run crashed under an automatic connection, '
        '${settled.failures} in a row',
      );
    }
    await _store(settled);
  }

  bool holdsBack(String serverId) {
    final holds = state.holdsBack(serverId);
    if (holds) {
      _logger.warning(
        'The automatic connection holds back after '
        '${state.failures} raises the engine did not survive',
      );
    }
    return holds;
  }

  /// Awaited, because the process that sends the raise may not live to write
  /// anything down afterwards.
  Future<void> raising(String serverId) async {
    _raisingHere = true;
    await _store(state.began(serverId, DateTime.now()));
  }

  /// If nothing came of the handed-over raise, this start is over.
  void raised() => _endLater();

  void _onStatus(ConnectionStatus status) {
    switch (status) {
      case ConnectionStatus.connected:
        if (state == StartRecord.clean || _survival != null) return;
        _survival = Timer(startSurvival, _survived);
      case ConnectionStatus.disconnected || ConnectionStatus.failed:
        _cancelSurvival();
        _endLater();
      case ConnectionStatus.connecting || ConnectionStatus.disconnecting:
        _cancelSurvival();
    }
  }

  /// Counted at once, while its raise is still on record.
  void _onFailure(AppFailure failure) {
    if (!_raisingHere) return;
    if (failure case TunnelFailure(reason: TunnelFailureReason.engineStopped)) {
      _raisingHere = false;
      final counted = state.engineStopped();
      _logger.warning(
        'The engine stopped under an automatic connection, '
        '${counted.failures} in a row',
      );
      unawaited(_store(counted));
      return;
    }
    _endLater();
  }

  /// A failure arrives as the state first and the reason after it, and only the
  /// reason says whether it counts.
  void _endLater() {
    if (_raisingHere) scheduleMicrotask(_endIfIdle);
  }

  /// A chain between two ways in is still the same start.
  void _endIfIdle() {
    if (!_raisingHere) return;
    if (ref.read(connectionFallbackControllerProvider).isRunning) return;
    switch (ref.read(connectionStateControllerProvider)) {
      case ConnectionStatus.disconnected || ConnectionStatus.failed:
        _raisingHere = false;
        unawaited(_store(state.ended()));
      case ConnectionStatus.connecting ||
          ConnectionStatus.connected ||
          ConnectionStatus.disconnecting:
        break;
    }
  }

  void _survived() {
    _survival = null;
    _raisingHere = false;
    if (state.failures > 0) {
      _logger.info('A tunnel held, and the automatic connection is back');
    }
    unawaited(_store(StartRecord.clean));
  }

  void _cancelSurvival() {
    _survival?.cancel();
    _survival = null;
  }

  Future<void> _store(StartRecord record) async {
    if (record == state) return;
    state = record;
    final preferences = ref.read(sharedPreferencesProvider);
    if (record == StartRecord.clean) {
      await preferences.forget(startRecordKey);
    } else {
      await preferences.persistString(
        startRecordKey,
        encodeStartRecord(record),
      );
    }
  }
}

@Riverpod(keepAlive: true)
bool automaticConnectionHeldBack(Ref ref) {
  if (!ref.watch(autoConnectControllerProvider)) return false;
  final server = ref.watch(activeServerProvider);
  return server != null &&
      ref.watch(startGuardControllerProvider).holdsBack(server.id);
}
