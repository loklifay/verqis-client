import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../domain/traffic/provider_rules.dart';
import '../home/connection_providers.dart';
import 'provider_rules_providers.dart';
import 'servers_providers.dart';

part 'server_removal_providers.g.dart';

const AppLogger _logger = AppLogger('servers');

/// The provider rule sets that left with their owners, by owner key.
typedef ProviderRuleSets = Map<String, ProviderRulesState>;

/// What a deletion took, for the undo that puts it back.
typedef Removal<T> = ({T taken, ProviderRuleSets ruleSets});

/// Deletes servers and groups with what hangs on them: a session riding one
/// of the servers goes down first, and the provider rule sets of the owners
/// gone go too. Kept out of [ServersController], which the session depends on.
@Riverpod(keepAlive: true)
class ServerRemoval extends _$ServerRemoval {
  @override
  void build() {}

  /// Null when the list had no such server.
  Future<Result<Removal<RemovedServer?>>> remove(String id) =>
      _removing({id}, (servers) => servers.remove(id));

  Future<Result<void>> putBack(Removal<RemovedServer> removal) =>
      _puttingBack(removal, (servers) => servers.putBack(removal.taken));

  Future<Result<Removal<List<RemovedServer>>>> removeAll(List<String> ids) =>
      _removing(ids.toSet(), (servers) => servers.removeAll(ids));

  Future<Result<void>> putBackAll(Removal<List<RemovedServer>> removal) =>
      _puttingBack(removal, (servers) => servers.putBackAll(removal.taken));

  /// [deleteGroups] for one group.
  Future<Result<Removal<RemovedGroup?>>> deleteGroup(
    String groupId, {
    required bool withServers,
  }) => deleteGroups([groupId], withServers: withServers);

  /// A session stays up when the servers stay, as without [withServers].
  Future<Result<Removal<RemovedGroup?>>> deleteGroups(
    List<String> groupIds, {
    required bool withServers,
  }) {
    final catalog = ref.read(serversControllerProvider).value?.catalog;
    return _removing({
      if (withServers && catalog != null)
        for (final id in groupIds) ...?catalog.groupWithId(id)?.serverIds,
    }, (servers) => servers.deleteGroups(groupIds, withServers: withServers));
  }

  Future<Result<void>> putGroupBack(Removal<RemovedGroup> removal) =>
      _puttingBack(removal, (servers) => servers.putGroupBack(removal.taken));

  /// The servers go only once no session rides them, so nothing is left
  /// raising a server that is gone. A stop refused keeps them all.
  Future<Result<Removal<T>>> _removing<T>(
    Set<String> serverIds,
    Future<Result<T>> Function(ServersController servers) remove,
  ) async {
    if (serverIds.isNotEmpty) {
      final stood = await ref
          .read(connectionStateControllerProvider.notifier)
          .standDownForAny(serverIds);
      if (stood case Failure(:final failure)) return Result.failure(failure);
    }
    switch (await remove(ref.read(serversControllerProvider.notifier))) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(:final value):
        await _forgetOnPlatform(serverIds);
        return Result.success((
          taken: value,
          ruleSets: await _forgetRuleSets(),
        ));
    }
  }

  /// What the platform keeps to raise a tunnel without the app, a pause
  /// included, would otherwise bring a deleted server back.
  Future<void> _forgetOnPlatform(Set<String> serverIds) async {
    if (serverIds.isEmpty) return;
    try {
      await ref.read(tunnelChannelProvider).forgetServers(serverIds);
    } on AppFailure catch (failure) {
      _logger.failure(
        'The platform kept a session of removed servers',
        failure,
      );
    }
  }

  /// A store that cannot be written keeps them until its next write.
  Future<ProviderRuleSets> _forgetRuleSets() async {
    final forgotten = await ref
        .read(providerRulesControllerProvider.notifier)
        .forgetOwnerless();
    switch (forgotten) {
      case Success(:final value):
        return value;
      case Failure(:final failure):
        _logger.failure('The rule sets of removed servers stayed', failure);
        return const {};
    }
  }

  Future<Result<void>> _puttingBack<T>(
    Removal<T> removal,
    Future<Result<void>> Function(ServersController servers) putBack,
  ) async {
    final result = await putBack(ref.read(serversControllerProvider.notifier));
    if (result case Failure()) return result;
    final rules = ref.read(providerRulesControllerProvider.notifier);
    if (await rules.putBack(removal.ruleSets) case Failure(:final failure)) {
      _logger.failure('The rule sets of restored servers stayed out', failure);
    }
    return result;
  }
}
