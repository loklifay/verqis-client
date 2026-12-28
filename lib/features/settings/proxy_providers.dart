import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/network/port_probe.dart';
import '../../data/platform/host_capabilities.dart' as capabilities;
import '../../data/storage/storage_providers.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../domain/settings/port_holder.dart';
import '../../domain/settings/proxy_profile.dart';
import '../home/connection_providers.dart';
import '../networks/trusted_networks_providers.dart';

part 'proxy_providers.g.dart';

/// No punctuation or look-alikes: the password is typed into a browser dialog
/// by hand.
const String _alphabet = 'abcdefghijkmnpqrstuvwxyz23456789';

const int _userLength = 8;
const int _passwordLength = 20;

const AppLogger _logger = AppLogger('proxy');

/// Windows through the service, Android in a foreground service of its own.
@Riverpod(keepAlive: true)
bool proxyModeSupported(Ref ref) => capabilities.proxyModeSupported;

@Riverpod(keepAlive: true)
PortProbe portProbe(Ref ref) => loopbackPortIsFree;

@Riverpod(keepAlive: true)
PortPicker portPicker(Ref ref) => freeLoopbackPort;

/// Asked when a refusal is shown, so the name is today's and not the one the
/// refusal saw.
@riverpod
Future<PortHolder?> portHolder(Ref ref, int port) => _holderOfPort(ref, port);

/// The refusal stays readable without a name: the question is only a nicety.
Future<PortHolder?> _holderOfPort(Ref ref, int port) async {
  try {
    return await ref.read(tunnelChannelProvider).portHolder(port);
  } on Object catch (error, stackTrace) {
    _logger.warning('The holder of port $port was not read', error, stackTrace);
    return null;
  }
}

@Riverpod(keepAlive: true)
class ProxyProfileController extends _$ProxyProfileController {
  /// What the disk holds, for a failed edit to fall back on.
  ProxyProfile _kept = ProxyProfile.disabled;

  /// Edits are shown at once and written in turn. Only the latest decides what
  /// is shown when a write fails, since each writes the whole profile.
  int _edits = 0;

  @override
  Future<ProxyProfile> build() async {
    if (!ref.watch(proxyModeSupportedProvider)) return ProxyProfile.disabled;
    try {
      final repository = await ref.watch(proxyRepositoryProvider.future);
      return _kept = switch (await repository.load()) {
        Success(:final value) => value,
        Failure(:final failure) => _unreadable(failure),
      };
    } on Object catch (error, stackTrace) {
      // Read while the session config is built: a throw would be retried forever.
      _logger.warning(
        'The proxy profile store would not open',
        error,
        stackTrace,
      );
      return ProxyProfile.disabled;
    }
  }

  /// Off when the profile is unreadable: a stale one would raise an interface.
  ProxyProfile _unreadable(AppFailure failure) {
    _logger.failure('The stored proxy profile is unreadable', failure);
    return ProxyProfile.disabled;
  }

  /// Switching it on draws the credentials if there are none: both engines
  /// refuse a port without them.
  Future<Result<void>> setMode(ProxyMode mode) => _mutate((profile) {
    if (mode == ProxyMode.off) return profile.copyWith(mode: mode);
    return profile.copyWith(
      mode: mode,
      user: profile.user.isEmpty ? _draw(_userLength) : profile.user,
      password: profile.password.isEmpty
          ? _draw(_passwordLength)
          : profile.password,
    );
  });

  Future<Result<void>> setPort(int port) =>
      _mutate((profile) => profile.copyWith(port: port));

  Future<PortHolder?> holderOf(int port) => _holderOfPort(ref, port);

  /// The port [live] holds is the session's own and never counts.
  Future<bool> portTaken(int port, {required ProxySession live}) async =>
      port != live.port && !await ref.read(portProbeProvider)(port);

  Future<Result<void>> setCredentials({
    required String user,
    required String password,
  }) => _mutate((profile) => profile.copyWith(user: user, password: password));

  /// The port keeps the old one until the session is raised again.
  Future<Result<void>> redrawPassword() =>
      _mutate((profile) => profile.copyWith(password: _draw(_passwordLength)));

  Future<Result<void>> setRulesApply({required bool apply}) =>
      _mutate((profile) => profile.copyWith(rulesApply: apply));

  Future<Result<void>> _mutate(
    ProxyProfile Function(ProxyProfile) change,
  ) async {
    final current = state.value ?? ProxyProfile.disabled;
    final updated = change(current);
    if (updated == current) return const Result.success(null);
    final edit = ++_edits;
    state = AsyncData(updated);
    final repository = await ref.read(proxyRepositoryProvider.future);
    switch (await repository.save(updated)) {
      case Success():
        _kept = updated;
        return const Result.success(null);
      case Failure(:final failure):
        if (edit == _edits) state = AsyncData(_kept);
        return Result.failure(failure);
    }
  }
}

String _draw(int length) {
  final random = Random.secure();
  return String.fromCharCodes([
    for (var index = 0; index < length; index++)
      _alphabet.codeUnitAt(random.nextInt(_alphabet.length)),
  ]);
}

/// The invitations to the shared port in force, null where it takes none. The
/// platform tells of an end with its next status, so the clock is read here.
@Riverpod(keepAlive: true)
class ProxyGuests extends _$ProxyGuests {
  /// The last number given out in this session.
  int _last = 0;

  @override
  List<ProxyGuest>? build() {
    final guests = ref.watch(
      proxySessionControllerProvider.select(
        (session) => session.shared ? session.guests : null,
      ),
    );
    if (guests == null) {
      _last = 0;
      return null;
    }
    final now = DateTime.now();
    final inForce = [
      for (final guest in guests)
        if (!guest.isOver(now)) guest,
    ];
    for (final guest in guests) {
      _last = max(_last, int.tryParse(guest.id) ?? 0);
    }
    DateTime? next;
    for (final ProxyGuest(:until) in inForce) {
      if (until != null && (next == null || until.isBefore(next))) next = until;
    }
    if (next != null) {
      final timer = Timer(next.difference(now), ref.invalidateSelf);
      ref.onDispose(timer.cancel);
      // A timer does not count the time the device slept.
      final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
      ref.onDispose(lifecycle.dispose);
    }
    return inForce;
  }

  /// The credentials are in the answer alone, null where the port refused.
  Future<Result<ProxyInvitation?>> invite(
    ProxyGuestTerm term, {
    required bool localNetwork,
  }) async {
    final invitation = ProxyInvitation(
      id: '${++_last}',
      user: _draw(_userLength),
      password: _draw(_passwordLength),
      term: term,
      localNetwork: localNetwork,
    );
    try {
      final taken = await ref
          .read(tunnelChannelProvider)
          .admitProxyGuest(invitation);
      return Result.success(taken ? invitation : null);
    } on AppFailure catch (failure) {
      _logger.failure('A guest was not let in', failure);
      return Result.failure(failure);
    }
  }

  Future<Result<void>> revoke(String id) async {
    try {
      await ref.read(tunnelChannelProvider).revokeProxyGuest(id);
      return const Result.success(null);
    } on AppFailure catch (failure) {
      _logger.failure('An invitation was not ended', failure);
      return Result.failure(failure);
    }
  }
}

/// Where a shared port would be heard before a session raises it, by the
/// rule a sharing session names its own. Asked again as the network moves.
@riverpod
Future<List<ProxyAddress>> plannedShareNetworks(Ref ref) async {
  ref
    ..watch(networkReachabilityControllerProvider)
    ..watch(serviceNetworkControllerProvider);
  try {
    return await ref.watch(tunnelChannelProvider).shareAddresses();
  } on Object catch (error, stackTrace) {
    // The screen says there is no address rather than staying blank.
    _logger.warning(
      'The networks a shared port would be heard on were not read',
      error,
      stackTrace,
    );
    return const [];
  }
}

/// [ProxyProfile.disabled] wherever no port can be raised.
@Riverpod(keepAlive: true)
ProxyProfile activeProxyProfile(Ref ref) {
  if (!ref.watch(proxyModeSupportedProvider)) return ProxyProfile.disabled;
  return ref.watch(proxyProfileControllerProvider).value ??
      ProxyProfile.disabled;
}
