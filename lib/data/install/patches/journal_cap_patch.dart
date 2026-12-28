import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../patch_host_hooks.dart';
import '../server_patch.dart';

/// Keeps the machine's systemd journal within [limit]. One file serves every
/// container and names each that asked, so the last to leave takes it away.
final class JournalCapPatch implements ServerPatch {
  const JournalCapPatch();

  static const String limit = '100M';
  static const String path = '/etc/systemd/journald.conf.d/99-verqis.conf';

  static const String _owner = '# verqis journal cap:';

  @override
  ServerPatchId get id => ServerPatchId.journalCap;

  @override
  PatchControl get control => PatchControl.toggle;

  @override
  Set<DockerContainer> get containers => const {
    ...DockerContainer.wireGuardFamily,
    DockerContainer.xray,
  };

  /// A limit somebody set is theirs, and may well be the lower one.
  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    final journal = await context.session.run(
      'test -d /run/systemd/system && command -v journalctl || true',
    );
    if (journal.stdout.trim().isEmpty) {
      return const PatchPrecheck.blocked(PatchFailureReason.journalUnavailable);
    }

    final limits = await context.session.run(_limitsCommand);
    for (final line in limits.stdout.split('\n')) {
      if (line.startsWith('$path:')) continue;
      final value = line.split('=').skip(1).join('=').trim();
      if (value.isEmpty) continue;
      return PatchPrecheck.blocked(
        PatchFailureReason.journalCapped,
        detail: value,
      );
    }
    return const PatchPrecheck.ready();
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final owners = await _owners(context);
    await _write(context, {...owners, context.containerName});

    final restarted = await context.session.run(_restartCommand);
    if (restarted.exitCode != 0) {
      throw const PatchFailure(PatchFailureReason.journalUnavailable);
    }
    // The limit alone waits for the next rotation.
    await context.session.run(
      'sudo journalctl --rotate --vacuum-size=$limit > /dev/null 2>&1',
    );
    return const PatchApplication();
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    final owners = await _owners(context);
    if (!owners.remove(context.containerName)) return;
    if (owners.isNotEmpty) return _write(context, owners);

    await context.session.run('sudo rm -f $path');
    await context.session.run(_restartCommand);
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async =>
      (await _owners(context)).contains(context.containerName)
      ? ServerPatchState.applied
      : ServerPatchState.absent;

  Future<Set<String>> _owners(ServerPatchContext context) async => {
    for (final line in (await readHostFile(context.session, path)).split('\n'))
      if (line.startsWith(_owner)) line.substring(_owner.length).trim(),
  };

  Future<void> _write(ServerPatchContext context, Set<String> owners) =>
      writeHostFile(context.session, path, contentFor(owners), mode: '0644');

  static String contentFor(Set<String> owners) =>
      '''
# Written by the Verqis client, one line for each container that asked.
${[for (final owner in owners) '$_owner $owner'].join('\n')}
[Journal]
SystemMaxUse=$limit
''';

  static const String _restartCommand =
      'sudo systemctl restart systemd-journald';

  /// Every place journald reads, a commented default left out.
  static const String _limitsCommand =
      "sudo sh -c 'grep -HsE \"^[[:space:]]*SystemMaxUse[[:space:]]*=\" "
      '/etc/systemd/journald.conf /etc/systemd/journald.conf.d/*.conf '
      '/run/systemd/journald.conf.d/*.conf '
      '/usr/local/lib/systemd/journald.conf.d/*.conf '
      "/usr/lib/systemd/journald.conf.d/*.conf || true'";
}
