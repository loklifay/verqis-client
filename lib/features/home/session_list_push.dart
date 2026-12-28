import 'dart:async';
import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/result.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../domain/connection/connection_state.dart';
import 'connection_providers.dart';

/// The list under [key] a live session should hold, as the config carries it.
/// Null without a session, so nothing is built for one nobody raised.
String? watchSessionList(Ref ref, String key) {
  final up = switch (ref.watch(connectionStateControllerProvider)) {
    ConnectionStatus.connected => true,
    ConnectionStatus.connecting =>
      ref.watch(connectingStageControllerProvider) != ConnectingStage.initial,
    _ => false,
  };
  if (!up) return null;
  return switch (ref.watch(activeTunnelConfigProvider)) {
    Success(:final value) => _listed(value, key),
    _ => null,
  };
}

String _listed(Map<String, Object?> config, String key) =>
    jsonEncode(config[key] ?? const <Object?>[]);

/// Hands the running session the list under one key wherever it differs from
/// what the session holds. One list is in flight at a time, the latest wanted
/// goes after it, and a list no session took goes again once one reports up.
final class SessionListPush {
  SessionListPush(
    this._ref,
    this._key, {
    required this._wanted,
    required this._send,
    this._prepare,
  });

  final Ref _ref;
  final String _key;
  final ProviderListenable<String?> _wanted;

  /// False where no session took the list or its answer was lost.
  final Future<bool> Function(List<Object?> entries) _send;

  /// What a list needs before it is sent. False holds it back.
  final Future<bool> Function(String listed)? _prepare;

  /// What the session is known to hold. Null before the first comparison, and
  /// from a send until its receipt.
  String? _held;

  /// Whether the config the session was raised with still tells what it holds.
  bool _asRaised = true;

  int _session = 0;
  bool _delivering = false;
  bool _sending = false;

  /// Asked for while a list was on its way.
  bool _again = false;

  void follow({required void Function() onSilent}) {
    _ref.listen(runningTunnelConfigProvider, (_, _) {
      _session++;
      _held = null;
      // A list still on its way may land in either session.
      _asRaised = !_sending;
    });
    _ref.listen(_wanted, (_, _) => unawaited(deliver()));
    final statuses = _ref
        .read(tunnelChannelProvider)
        .status
        .where((status) => status.status == ConnectionStatus.connected)
        .listen((_) => unawaited(deliver()), onError: (Object _) => onSilent());
    _ref.onDispose(statuses.cancel);
  }

  Future<void> deliver() async {
    if (_delivering) {
      _again = true;
      return;
    }
    _delivering = true;
    try {
      while (_ref.mounted) {
        _again = false;
        final listed = _ref.read(_wanted);
        if (listed == null || _holds(listed)) return;
        final session = _session;
        if (_prepare case final prepare?) {
          final ready = await prepare(listed);
          if (!_ref.mounted) return;
          if (!ready) {
            if (_again) continue;
            return;
          }
          if (session != _session || listed != _ref.read(_wanted)) continue;
        }
        if (!await _hand(listed) && !_again) return;
      }
    } finally {
      _delivering = false;
    }
  }

  Future<bool> _hand(String listed) async {
    final entries = jsonDecode(listed);
    if (entries is! List<Object?>) return false;
    final session = _session;
    _held = null;
    _asRaised = false;
    _sending = true;
    try {
      final taken = await _send(entries);
      if (taken && session == _session) _held = listed;
      return taken;
    } finally {
      _sending = false;
    }
  }

  bool _holds(String listed) {
    final held = _held ??= _asRaised ? _raisedWith() : null;
    if (listed != held) return false;
    _held = listed;
    return true;
  }

  String? _raisedWith() => switch (_ref.read(runningTunnelConfigProvider)) {
    final running? => _listed(running, _key),
    null => null,
  };
}
