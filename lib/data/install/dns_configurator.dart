import 'dart:convert';
import 'dart:math';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/device_names.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../../domain/service/service_container.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../ssh/ssh_session.dart';
import 'amnezia_dns_upstream.dart';
import 'container_scan.dart';
import 'docker_output.dart';

const AppLogger _logger = AppLogger('dns');

abstract final class AmneziaDns {
  static const String containerName = 'amnezia-dns';

  static const String address = '172.29.172.254';

  static const String configDirectory = '/opt/unbound/etc/unbound';

  /// The client's alone, so a move carries it whole. The image includes every
  /// `.conf` here into the `server:` clause.
  static const String dataDirectory = '$configDirectory/verqis';

  /// Where an older client kept it. [adoptEarlierDnsLayout] links it over.
  static const String legacyDataDirectory = '$configDirectory/amnezia';

  /// Mounted on [dataDirectory] by `dns/run_container.sh`, which moves an older
  /// client's volume over when it recreates the container.
  static const String dataVolume = 'verqis-dns-data';

  static const String zonesFile = '$dataDirectory/zones.conf';

  /// Apart from [zonesFile], so the two writers do not erase each other.
  static const String devicesFile = '$dataDirectory/devices.conf';

  static const String forwardFile = '$configDirectory/forward-records.conf';

  static const String mainFile = '$configDirectory/unbound.conf';

  /// Written by the image. A resolver installed before it lacks the line.
  static const String includeLine = 'include: $dataDirectory/*.conf';

  /// The root forward-zone, in the data directory so it travels with a move.
  /// [includeLine] misses it.
  static const String forwardDirectory = '$dataDirectory/forward';

  static const String upstreamFile = '$forwardDirectory/upstream.conf';

  /// The forwarding that recursion replaced, restored when it is turned off.
  /// Not a `.conf`, so unbound never reads it.
  static const String keptForwardingFile = '$forwardDirectory/upstream.kept';

  /// Last in [forwardFile], where a clause may start.
  static const String forwardIncludeLine = 'include: $forwardDirectory/*.conf';

  /// First in [forwardFile], in the server clause: a refusal then says why,
  /// which [probeAmneziaDns] reads. unbound 1.16 and later.
  static const String edeLine = 'ede: yes';
}

/// The image's default, line for line as the Dockerfile writes it.
const String forwardingToCloudflare =
    'forward-zone:\n'
    '   name: .\n'
    '   forward-tls-upstream: yes\n'
    '   forward-addr: 1.1.1.1@853#cloudflare-dns.com\n'
    '   forward-addr: 1.0.0.1@853#cloudflare-dns.com\n';

const String _recursion =
    '# Written by the Verqis client. Empty on purpose: unbound asks the root '
    'servers itself.\n';

final RegExp _forwardZone = RegExp(r'^\s*forward-zone:', multiLine: true);

/// The root forward-zone file: forwarding or recursion, the resolvers it
/// names, and the text a write replaces only while it still stands. [ipv6] is
/// false where unbound sends nothing over IPv6, upstream included.
typedef AmneziaDnsForwarding = ({
  bool recursive,
  UpstreamZone? upstream,
  String file,
  bool ipv6,
});

/// Read off the container, as anyone with SSH may change it.
Future<AmneziaDnsForwarding> readAmneziaDnsForwarding(
  SshSession session,
) async {
  await adoptEarlierDnsLayout(session);
  final file = await session.readTextFromContainer(
    AmneziaDns.containerName,
    AmneziaDns.upstreamFile,
  );
  final ipv6 = await _inContainer(
    session,
    r'"$(command -v unbound-checkconf || echo /opt/unbound/sbin/unbound-checkconf)"'
    ' -o do-ip6 ${AmneziaDns.mainFile}',
  );
  return (
    recursive: !_forwardZone.hasMatch(file),
    upstream: readUpstream(file),
    file: file,
    ipv6: switch ((ipv6.exitCode, ipv6.stdout.trim())) {
      (0, 'yes') => true,
      (0, 'no') => false,
      _ => throw _unasked(ipv6),
    },
  );
}

/// A check that did not run says nothing of the resolver.
AppFailure _unasked(SshCommandResult result) =>
    containerMissingFailure(result.output, AmneziaDns.containerName) ??
    const ServerFailure(ServerFailureReason.dockerFailed);

/// Forwarding is restored as it stood before recursion, else the image's default.
/// Unreachable roots fail with [ServerFailureReason.resolverRootsUnreachable],
/// an unanswering forwarder with [ServerFailureReason.resolverForwardingUnreachable].
Future<void> writeAmneziaDnsRecursion({
  required SshSession session,
  required bool recursive,
  required String replacing,
}) async {
  if (recursive) {
    await _askThrough(
      session,
      _recursion,
      unanswered: ServerFailureReason.resolverRootsUnreachable,
    );
    return _writeZoneFile(
      session: session,
      path: AmneziaDns.upstreamFile,
      content: _recursion,
      keepForwarding: true,
      replacing: replacing,
    );
  }
  await adoptEarlierDnsLayout(session);
  final kept = await session.readTextFromContainer(
    AmneziaDns.containerName,
    AmneziaDns.keptForwardingFile,
  );
  final forwarding = _forwardZone.hasMatch(kept)
      ? kept
      : forwardingToCloudflare;
  await _askThrough(
    session,
    forwarding,
    unanswered: ServerFailureReason.resolverForwardingUnreachable,
  );
  return _writeZoneFile(
    session: session,
    path: AmneziaDns.upstreamFile,
    content: forwarding,
    replacing: replacing,
  );
}

/// False where [replacing], the file the resolvers were read from, recurses
/// and has no root zone to write into. A set none of whose resolvers answers
/// fails with [ServerFailureReason.resolverUpstreamUnreachable] unless [unchecked].
Future<bool> writeAmneziaDnsUpstream({
  required SshSession session,
  required List<UpstreamResolver> resolvers,
  required String replacing,
  bool unchecked = false,
}) async {
  if (resolvers.isEmpty) {
    throw ArgumentError.value(resolvers, 'resolvers', 'must not be empty');
  }
  final written = withUpstream(replacing, resolvers);
  if (written == null) return false;
  if (!unchecked) {
    await _askThrough(
      session,
      written,
      unanswered: ServerFailureReason.resolverUpstreamUnreachable,
    );
  }
  await _writeZoneFile(
    session: session,
    path: AmneziaDns.upstreamFile,
    content: written,
    replacing: replacing,
  );
  return true;
}

/// Run before the swap: a written root zone that answers nothing leaves every
/// device without names until a rollback. The staged copy is no `*.conf`, so
/// unbound's own include does not take it.
Future<void> _askThrough(
  SshSession session,
  String zoneFile, {
  required ServerFailureReason unanswered,
}) async {
  final name = upstreamProbeName(await _refusedNames(session));
  if (name == null) return;
  final staged = _stagedDnsPath(AmneziaDns.upstreamFile, _random);
  await session.uploadTextToContainer(
    AmneziaDns.containerName,
    zoneFile,
    staged,
  );
  final said = await _inContainer(
    session,
    '${_fresh}fresh $name $staged; asked=\$?; rm -f $staged'
    '; [ \$asked -eq 0 ] && echo $amneziaDnsReady',
  );
  if (!said.stdout.contains(amneziaDnsReady)) {
    _logger.warning('the new root zone did not answer the server');
    throw ServerFailure(unanswered);
  }
}

Future<List<String>> _refusedNames(SshSession session) async => _namesBanned(
  await session.readTextFromContainer(
    AmneziaDns.containerName,
    AmneziaDns.zonesFile,
  ),
);

/// `timeout` for probes sent into the container: busybox leaves its watcher an
/// orphan, which unbound as PID 1 of an image without `tini` never reaps.
const String _bounded =
    r'''bounded() { _bs=$(($1 * 10)); shift; "$@" & _bp=$!; _bt=0'''
    r'''; while kill -0 $_bp 2>/dev/null; do [ $_bt -ge $_bs ] && { kill $_bp 2>/dev/null; break; }'''
    r'''; sleep 0.1; _bt=$((_bt + 1)); done; wait $_bp; }; ''';

/// Bypasses the unbound cache: libunbound reads the zones in the file `$2` and
/// asks afresh, over TLS by the name in `forward-addr`, with the families and
/// source addresses of the running unbound. Exits zero on SERVFAIL.
const String _fresh =
    '$_bounded'
    r'''fresh() { conf=$(mktemp /tmp/verqis-dns-fresh.XXXXXX)'''
    r'''; printf 'server:\n  tls-cert-bundle: /etc/ssl/certs/ca-certificates.crt\n' > $conf'''
    r'''; for o in do-ip4 do-ip6 outgoing-interface; do "$(command -v unbound-checkconf || echo /opt/unbound/sbin/unbound-checkconf)" -o $o '''
    '${AmneziaDns.mainFile}'
    r''' 2>/dev/null | sed "s|^|  $o: |"; done >> $conf'''
    r'''; printf '  include: %s\n' "$2" >> $conf'''
    r'''; said=$(bounded 10 "$(command -v unbound-host || echo /opt/unbound/sbin/unbound-host)" -C $conf -t A "$1" 2>/dev/null)'''
    r'''; rm -f $conf; case "$said" in *' has address '*) return 0;; esac; return 1; }; ''';

Future<bool> isAmneziaDnsInstalled(SshSession session) async =>
    (await scanServer(session)).hasAmneziaDns;

/// Built before `tini` became its first process: unbound as PID 1 reaps no
/// orphan, and a container short of processes cannot be configured.
/// False when the container does not say.
Future<bool> isAmneziaDnsImageOutdated(SshSession session) async {
  final first = await _inContainer(session, 'cat /proc/1/comm');
  final name = first.stdout.trim();
  return name.isNotEmpty && name != 'tini';
}

const String _rebuilt = 'verqis_dns=rebuilt';
const String _unbuilt = 'verqis_dns=unbuilt';
const String _restored = 'verqis_dns=restored';
const String _nextImage = 'verqis-dns-next';

/// Builds the image of [dockerfile] while the old container still answers,
/// then swaps the container over the same data volume. One that does not come
/// up or answer gives way to the old image again.
Future<void> rebuildAmneziaDnsImageOn({
  required SshSession session,
  required String dockerfile,
  required String runContainer,
}) async {
  const folder = '/opt/amnezia/${AmneziaDns.containerName}';
  await session.run('sudo mkdir -p $folder && sudo rm -f $folder/Dockerfile');
  await session.uploadFile('$folder/Dockerfile', utf8.encode(dockerfile));
  const name = AmneziaDns.containerName;
  final answers = _exec('$_answersLocally; echo $amneziaDnsReady');
  final rebuilt = await session.run(
    _underHostLock(
      'docker build --pull --force-rm -t $_nextImage $folder 2>&1'
      ' || { echo $_unbuilt; exit 0; }'
      "; old=\$(docker inspect -f '{{.Image}}' $name)"
      '; docker rm -f $name > /dev/null'
      '; docker tag $_nextImage $name && docker rmi $_nextImage > /dev/null'
      '; up() { $runContainer\n'
      '}; ready() { $answers | grep -q $amneziaDnsReady; }'
      r'; if up && ready; then docker rmi $old > /dev/null 2>&1'
      '; echo $_rebuilt; exit 0; fi'
      r'; docker rm -f '
      '$name > /dev/null 2>&1'
      r'; docker tag $old '
      '$name && up > /dev/null; echo $_restored',
    ),
  );
  final said = rebuilt.stdout;
  if (said.contains(_rebuilt)) return;
  if (said.contains(_unbuilt)) {
    _logger.warning('the resolver image did not build; the old one stays');
    throw containerBuildFailure(said) ??
        const ServerFailure(ServerFailureReason.dockerFailed);
  }
  _logger.warning(
    said.contains(_restored)
        ? 'the rebuilt resolver did not answer; the old image is back'
        : 'the resolver image was not swapped',
  );
  throw const ServerFailure(ServerFailureReason.dockerFailed);
}

/// Read off the stored server. For a server imported by key the key is the
/// only scan there is ([withResolverTheKeyNames]), with SSH the scan decides.
bool hasAmneziaDns(Server? server) =>
    server != null &&
    server.serviceContainers.any(
      (container) => container.service == ServiceContainer.amneziaDns,
    );

/// Over the `dns1` a key carries, which is nearly always the exporting
/// device's settings rather than anybody's choice.
bool usesAmneziaDns(Server server, TrafficPolicy policy) =>
    policy.useAmneziaDns && hasAmneziaDns(server);

/// A key issued before the resolver was installed says nothing of it, and a
/// server without SSH is never scanned, so the session asks the address
/// itself. A source's servers are not the user's to install anything on.
bool seeksAmneziaDns(
  Server server,
  TrafficPolicy policy, {
  required bool fromSource,
}) =>
    policy.useAmneziaDns &&
    !fromSource &&
    server.credentials == null &&
    !server.isLocalSession &&
    !hasAmneziaDns(server);

/// Records the resolver a key names by `dns1` as a service, so the server
/// shows it the way a scan would.
Server withResolverTheKeyNames(Server server) =>
    server.credentials != null || server.dns1 != AmneziaDns.address
    ? server
    : withAmneziaDnsService(server);

/// For a resolver learned other than by a scan of [server].
Server withAmneziaDnsService(Server server) {
  if (hasAmneziaDns(server)) return server;
  return server.withService(
    ContainerConfig(
      containerName: AmneziaDns.containerName,
      protocolConfig: OpaqueProtocolConfig(
        server: const {},
        client: const {},
        protocolName: ServiceContainer.amneziaDns.settingsKey,
      ),
    ),
  );
}

/// For a resolver that stopped answering where nothing scans the server: the
/// key's own `dns1` takes over, or the settings' where the key named it too.
Server withoutAmneziaDns(Server server) {
  final dropped = server.withoutContainer(AmneziaDns.containerName);
  return server.dns1 == AmneziaDns.address
      ? dropped.copyWith(clearPrimaryDns: true)
      : dropped;
}

/// A missing name ends the search. A refusal sends a stub to its next resolver,
/// and a session nearly always names a public one behind this.
const String _banned = 'always_nxdomain';

String unboundZones(Iterable<String> names) {
  final lines = <String>[
    '# Written by the Verqis client. Edited here, it is overwritten.',
  ];
  final seen = <String>{};
  for (final name in names) {
    if (name.isEmpty || !seen.add(name)) continue;
    lines.add('local-zone: "$name." $_banned');
  }
  return '${lines.join('\n')}\n';
}

/// The list and the file it was read from, which a write compares under the
/// host lock, so another device's edit since is refused.
typedef RefusedZoneList = ({List<String> names, String file});

/// Read off the container, since anyone with SSH may edit the list. One written
/// with refusals is put on [_banned] here.
Future<RefusedZoneList> readRefusedZones(SshSession session) async {
  await adoptEarlierDnsLayout(session);
  var text = await session.readTextFromContainer(
    AmneziaDns.containerName,
    AmneziaDns.zonesFile,
  );
  final banning = text.replaceAllMapped(
    _refusal,
    (line) => '${line.group(1)}$_banned',
  );
  if (banning != text) {
    try {
      await _writeZoneFile(
        session: session,
        path: AmneziaDns.zonesFile,
        content: banning,
        replacing: text,
      );
      text = banning;
    } on ServerFailure catch (failure) {
      _logger.warning(
        'the list still answers with refusals: ${failure.reason.name}',
      );
    }
  }
  return (names: _namesBanned(text), file: text);
}

List<String> _namesBanned(String text) => [
  for (final match in _bannedLine.allMatches(text)) ?match.group(1),
];

final RegExp _bannedLine = RegExp(
  r'^[ \t]*local-zone:[ \t]*"([^"]+)\."[ \t]+(?:refuse|always_nxdomain)[ \t]*$',
  multiLine: true,
);

/// How the list was written before.
final RegExp _refusal = RegExp(
  r'^([ \t]*local-zone:[ \t]*"[^"]+\."[ \t]+)refuse(?=[ \t]*$)',
  multiLine: true,
);

/// [replacing] is the file the names were read from, null to write over
/// whatever stands.
Future<void> writeRefusedZones({
  required SshSession session,
  required Iterable<String> names,
  String? replacing,
}) => _writeZoneFile(
  session: session,
  path: AmneziaDns.zonesFile,
  content: unboundZones(names),
  replacing: replacing,
);

/// `static`, so a query for an unknown device name does not go upstream.
String _unboundDevices(Map<String, List<String>> devices) {
  final lines = <String>[
    '# Written by the Verqis client. Edited here, it is overwritten.',
    'local-zone: "$deviceZone." static',
  ];
  for (final entry in devices.entries) {
    for (final address in entry.value) {
      lines.add(
        'local-data: "${entry.key}. '
        '${address.contains(':') ? 'AAAA' : 'A'} $address"',
      );
    }
  }
  return '${lines.join('\n')}\n';
}

/// A command and what it printed before the zone was worked out. Any other
/// output under the lock means the zone is out of date.
typedef ZoneSources = ({String command, String read});

Future<void> writeUnboundDevices({
  required SshSession session,
  required Map<String, List<String>> devices,
  ZoneSources? sources,
}) => _writeZoneFile(
  session: session,
  path: AmneziaDns.devicesFile,
  content: _unboundDevices(devices),
  sources: sources,
);

/// Skips the restart when nothing changed, as it costs every device a second of
/// resolution. A file unbound refuses, or does not come back with, is put back.
Future<void> _writeZoneFile({
  required SshSession session,
  required String path,
  required String content,
  bool keepForwarding = false,
  String? replacing,
  ZoneSources? sources,
}) async {
  var [forward, current, pending] = await session.readTextsFromContainer(
    AmneziaDns.containerName,
    [AmneziaDns.forwardFile, path, '$path.pending'],
  );
  if (!_isCurrentLayout(forward)) {
    await adoptEarlierDnsLayout(session);
    [current, pending] = await session.readTextsFromContainer(
      AmneziaDns.containerName,
      [path, '$path.pending'],
    );
  }
  if (replacing != null && current != replacing) {
    throw const ServerFailure(ServerFailureReason.changedElsewhere);
  }
  if (current == content && pending.isEmpty) return;

  final staged = _stagedDnsPath(path, _random);
  await session.uploadTextToContainer(
    AmneziaDns.containerName,
    content,
    staged,
  );
  String? read;
  if (replacing != null) {
    read = '$staged.read';
    await session.uploadTextToContainer(
      AmneziaDns.containerName,
      replacing,
      read,
    );
  }
  final written = await session.run(
    _underHostLock(
      _transaction(
        path,
        staged,
        read: read,
        keepForwarding: keepForwarding,
        sources: sources,
      ),
    ),
  );
  final said = written.stdout;
  if (said.contains(amneziaDnsWritten)) return;
  if (said.contains(_unrecovered)) {
    _logger.warning('an unfinished write could not be put back, $path left');
    throw const ServerFailure(ServerFailureReason.dockerFailed);
  }
  if (said.contains(_changed)) {
    _logger.info('$path changed since it was read, nothing written');
    throw const ServerFailure(ServerFailureReason.changedElsewhere);
  }
  if (said.contains('verqis_dns=refused')) {
    _logger.warning('unbound-checkconf refused $path, put back');
    throw const ServerFailure(ServerFailureReason.containerRefused);
  }
  if (said.contains('verqis_dns=rolled_back')) {
    _logger.warning('unbound did not answer with the new $path, put back');
    throw const ServerFailure(ServerFailureReason.containerRefused);
  }
  if (containerMissingFailure(written.output, AmneziaDns.containerName)
      case final AppFailure missing) {
    throw missing;
  }
  if (said.contains('verqis_dns=stuck')) {
    _logger.warning('unbound did not come back after $path was put back');
    throw const ServerFailure(ServerFailureReason.serviceNotListening);
  }
  throw const ServerFailure(ServerFailureReason.dockerFailed);
}

final Random _random = Random.secure();

/// One per write, so two clients never stage under one name.
String _stagedDnsPath(String path, Random random) =>
    '$path.new.${random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')}';

/// On the host, as a restart kills a lock held inside the container. The
/// kernel drops the lock with the shell. No `-w`: busybox's flock has none.
String _underHostLock(String script) =>
    'sudo flock /run/verqis-dns.lock sh -c ${quoteForShell(script)}';

String _exec(String script) =>
    'docker exec ${AmneziaDns.containerName} sh -c ${quoteForShell(script)}';

/// Swaps, restarts and asks, and puts the file back if unbound does not come
/// back with it. A write cut off on the way is put back by the next one first.
String _transaction(
  String path,
  String staged, {
  required String? read,
  required bool keepForwarding,
  required ZoneSources? sources,
}) {
  const restart = 'docker restart ${AmneziaDns.containerName}';
  final asked = _exec('$_answersLocally; echo $amneziaDnsReady');
  return 'recovered=\$(${_exec(_recoverScript)})'
      '; case "\$recovered" in *$_unrecovered*) echo $_unrecovered; exit 1;;'
      ' *$_recovered*) $restart > /dev/null 2>&1'
      ' && waited=\$($asked);; esac'
      '${sources == null ? '' : _sourcesUnchanged(staged, sources)}'
      '; put_back() { ${_exec(_restoreCommand(path))} && $restart > /dev/null'
      ' && back=\$($asked)'
      ' && case "\$back" in *$amneziaDnsReady*) echo verqis_dns=rolled_back;;'
      ' *) echo verqis_dns=stuck;; esac || echo verqis_dns=stuck; }'
      '; swapped=\$(${_exec(_swapScript(path, staged, read: read, keepForwarding: keepForwarding))} 2>&1)'
      ' || { echo "\$swapped"; exit 1; }'
      '; case "\$swapped" in *$_unchanged*) echo $amneziaDnsWritten; exit 0;;'
      ' *$_changed*) echo $_changed; exit 0;;'
      ' *$_staged*) ;; *) echo verqis_dns=refused; exit 0;; esac'
      '; restarted=\$($restart 2>&1 > /dev/null)'
      ' || { echo "\$restarted"; put_back; exit 1; }'
      '; answer=\$($asked)'
      '; case "\$answer" in *$amneziaDnsReady*)'
      ' ${_exec('rm -f $path.pending')}; echo $amneziaDnsWritten;;'
      ' *) put_back;; esac';
}

/// Restores the previous file of an unfinished write, or removes the file where
/// there was none. Staged copies are swept once an hour old, as another client
/// may be staging one before it takes the lock.
final String _recoverScript = [
  for (final path in _writtenFiles)
    'if [ -f $path.pending ]; then { if [ -f $path.bak ]; then mv -f $path.bak $path;'
        ' elif [ "\$(cat $path.pending)" = absent ]; then rm -f $path; fi; }'
        ' && rm -f $path.pending && echo $_recovered || echo $_unrecovered; fi',
  _sweepStaged,
].join('; ');

const List<String> _writtenFiles = [
  AmneziaDns.upstreamFile,
  AmneziaDns.zonesFile,
  AmneziaDns.devicesFile,
];

/// The masks are [_stagedDnsPath]'s. The slash follows the link an older
/// client's resolver has in place of the directory.
final String _sweepStaged =
    'find ${AmneziaDns.dataDirectory}/ \\( ${[
      for (final path in _writtenFiles) ...["-name '${_baseName(path)}.new.????????'", "-name '${_baseName(path)}.new.????????.read'"],
    ].join(' -o ')} \\) -mmin +60 -exec rm -f {} + 2>/dev/null';

String _baseName(String path) => path.substring(path.lastIndexOf('/') + 1);

/// A container that reads as empty is stopped, maybe by the very file left
/// unfinished, and `docker exec` reaches nothing in it. A helper from the same
/// image with its volumes puts the file back, and the restart starts it again.
Future<void> _recoverStopped(SshSession session) async {
  const restart = 'docker restart ${AmneziaDns.containerName}';
  final asked = _exec('$_answersLocally; echo $amneziaDnsReady');
  final result = await session.run(
    _underHostLock(
      'recovered=\$(docker run --rm --volumes-from ${AmneziaDns.containerName}'
      ' --entrypoint sh ${AmneziaDns.containerName}'
      ' -c ${quoteForShell('$_linkLegacyData; $_recoverScript')})'
      '; case "\$recovered" in *$_unrecovered*) echo $_unrecovered; exit 1;;'
      ' *$_recovered*) $restart > /dev/null 2>&1 && waited=\$($asked)'
      '; echo $_recovered;; esac',
    ),
  );
  if (result.stdout.contains(_unrecovered)) {
    _logger.warning('an unfinished write in a stopped resolver stayed');
    throw const ServerFailure(ServerFailureReason.dockerFailed);
  }
  if (result.stdout.contains(_recovered)) {
    _logger.info('an unfinished write in a stopped resolver was put back');
  }
}

const String _recovered = 'verqis_dns=recovered';
const String _unrecovered = 'verqis_dns=unrecovered';

/// Compared under the lock: another client may have written the same list
/// since this one read it. unbound-checkconf sits on the path of the port's
/// image and under /opt/unbound/sbin in the original's.
String _swapScript(
  String path,
  String staged, {
  required String? read,
  required bool keepForwarding,
}) =>
    'if cmp -s $staged $path; then rm -f $staged${read == null ? '' : ' $read'}; echo $_unchanged; exit 0; fi'
    '${read == null ? '' : _sinceRead(path, staged, read)}'
    '${keepForwarding ? _keepForwarding : ''}'
    '; if [ -f $path ]; then cp -p $path $path.bak && echo existed > $path.pending;'
    ' else rm -f $path.bak && echo absent > $path.pending; fi'
    ' && mv -f $staged $path'
    r' && if "$(command -v unbound-checkconf || echo /opt/unbound/sbin/unbound-checkconf)"'
    ' ${AmneziaDns.mainFile} > /dev/null 2>&1;'
    ' then echo $_staged;'
    ' else ${_restoreCommand(path)}; fi'
    r'; status=$?'
    '; rm -f $staged'
    r'; exit $status';

String _sourcesUnchanged(String staged, ZoneSources sources) =>
    '; if [ "\$(${sources.command})" != ${quoteForShell(sources.read)} ];'
    ' then ${_exec('rm -f $staged')}; echo $_changed; exit 0; fi';

const String _keepForwarding =
    "; if grep -q '^[[:space:]]*forward-zone:' ${AmneziaDns.upstreamFile}"
    '; then cp -p ${AmneziaDns.upstreamFile} ${AmneziaDns.keptForwardingFile}; fi';

/// A missing file reads as empty, so an empty copy stands for it.
String _sinceRead(String path, String staged, String read) =>
    '; if { [ -f $path ] && cmp -s $read $path; } || { [ ! -f $path ] && [ ! -s $read ]; }'
    '; then rm -f $read; else rm -f $staged; rm -f $read; echo $_changed; exit 0; fi';

String _restoreCommand(String path) =>
    'if [ -f $path.bak ]; then mv -f $path.bak $path; else rm -f $path; fi'
    ' && rm -f $path.pending';

Future<SshCommandResult> _inContainer(SshSession session, String script) =>
    session.run('sudo ${_exec(script)}');

const String _staged = 'verqis_dns=staged';
const String _unchanged = 'verqis_dns=unchanged';
const String _changed = 'verqis_dns=changed';
const String amneziaDnsWritten = 'verqis_dns=written';
const String amneziaDnsReady = 'verqis_dns=ready';

/// Waits out a restart for unbound to answer `localhost`, which it holds
/// itself, over both transports a client asks it on.
const String _answersLocally =
    '$_bounded'
    r'''answers() { bounded 3 drill $1 $2 @127.0.0.1 2>/dev/null | grep -q 'rcode: NOERROR'; }'''
    r'; end=$(($(date +%s) + 30)); until answers -u localhost && answers -t localhost'
    r'; do [ $(date +%s) -ge $end ] && { echo verqis_dns=down; exit 0; }'
    '; sleep 1; done';

enum DnsHealth {
  /// unbound does not answer even the names it holds itself.
  down,

  /// No upstream takes a TCP connection: the machine's way out to port 853 is
  /// closed.
  upstreamClosed,

  /// The connections open and no answer comes back. An open port says nothing
  /// of TLS: the certificate, a stalled resolver and a failed validation all
  /// look the same from here.
  upstreamUnanswered,

  /// Upstream does not answer, and the image has neither `nc` nor `bash` to
  /// tell a closed port from refused TLS.
  upstreamSilent,

  /// Resolving by itself, and no root server takes a TCP connection on 53.
  rootsClosed,

  /// Resolving by itself, and the root servers do not answer.
  rootsSilent,

  /// An answer came, and unbound refused it by DNSSEC, as its Extended DNS
  /// Error says: a path that rewrites answers, or the server's clock.
  dnssecBogus,

  /// The same, the signatures expired or not yet valid: the server's clock.
  dnssecClock,

  /// unbound answers, and every name this check could ask outward is on the
  /// refusal list, which answers it locally.
  upstreamUnchecked,

  /// unbound answers, perhaps from its cache, and the same upstream asked
  /// afresh does not: refused TLS and a wrong TLS name among the reasons.
  upstreamUnconfirmed,

  ready,
}

/// `localhost` is answered by unbound itself, so it tells a resolver that is not
/// running from one that cannot reach upstream. `drill` exits zero on SERVFAIL,
/// hence the rcode.
Future<DnsHealth> probeAmneziaDns(
  SshSession session, {
  bool upstream = true,
}) async {
  final refused = upstream ? await _refusedNames(session) : const <String>[];
  final name = upstreamProbeName(refused);
  final outward = name == null
      ? ''
      : r'; end=$(($(date +%s) + 20))'
            '; until answers -u $name && answers -t $name'
            r'; do [ $(date +%s) -ge $end ] && { ede '
            '$name; reach; exit 0; }'
            '; sleep 1; done'
            '; fresh $name ${AmneziaDns.forwardFile}'
            ' || { echo $_unconfirmed; exit 0; }';
  const reach =
      r'''reach() { upstream=$(sed -n 's/^[[:space:]]*forward-addr:[[:space:]]*\([^@#[:space:]]*\)@\([0-9]*\).*/\1 \2/p' '''
      '${AmneziaDns.forwardFile} ${AmneziaDns.forwardDirectory}/*.conf'
      r''' 2>/dev/null)'''
      r'''; if [ -n "$upstream" ]; then open=unanswered; closed=closed; silent=silent'''
      r"; else upstream=$(printf '%s\n'"
      " '$_rootA 53' '$_rootK 53')"
      r'; open=roots_silent; closed=roots_closed; silent=roots_silent; fi'
      r'''; if command -v nc > /dev/null; then tcp_open() { bounded 4 nc -z -w 3 "$1" "$2"; }'''
      r'''; elif command -v bash > /dev/null; then tcp_open() { bounded 3 bash -c "</dev/tcp/$1/$2"; }'''
      r'''; else echo verqis_dns=$silent; return; fi'''
      r'''; opened=$(echo "$upstream" | while read -r address port; do tcp_open "$address" "$port" 2>/dev/null && echo yes; done)'''
      r'; [ -n "$opened" ] && echo verqis_dns=$open || echo verqis_dns=$closed; }; ';
  final answers = await _inContainer(
    session,
    '$reach$_ede$_fresh$_answersLocally${upstream ? outward : ''}'
    '; echo $amneziaDnsReady',
  );
  final said = answers.stdout;
  if (said.contains(_unconfirmed)) return DnsHealth.upstreamUnconfirmed;
  if (said.contains(amneziaDnsReady)) {
    return upstream && name == null
        ? DnsHealth.upstreamUnchecked
        : DnsHealth.ready;
  }
  switch (int.tryParse(_edeCode.firstMatch(said)?.group(1) ?? '')) {
    case 7 || 8:
      return DnsHealth.dnssecClock;
    case 6 || 9 || 10 || 11 || 12:
      return DnsHealth.dnssecBogus;
  }
  if (said.contains('verqis_dns=unanswered')) {
    return DnsHealth.upstreamUnanswered;
  }
  if (said.contains('verqis_dns=closed')) return DnsHealth.upstreamClosed;
  if (said.contains('verqis_dns=silent')) return DnsHealth.upstreamSilent;
  if (said.contains('verqis_dns=roots_closed')) return DnsHealth.rootsClosed;
  if (said.contains('verqis_dns=roots_silent')) return DnsHealth.rootsSilent;
  if (said.contains('verqis_dns=down')) return DnsHealth.down;
  throw _unasked(answers);
}

/// The resolvers of [zone] that do not answer the server, each asked alone,
/// afresh and without `forward-first`. Null where nothing was asked: one
/// resolver, or every probe name on the refusal list.
Future<Set<UpstreamResolver>?> silentUpstream(
  SshSession session,
  UpstreamZone zone,
) async {
  if (zone.resolvers.length < 2) return null;
  final name = upstreamProbeName(await _refusedNames(session));
  if (name == null) return null;
  final asks = [
    for (final (index, resolver) in zone.resolvers.indexed)
      r'{ alone=$(mktemp /tmp/verqis-dns-one.XXXXXX)'
          '; printf %s ${quoteForShell(_aloneZone(resolver, tls: zone.tls))}'
          r' > $alone'
          '; fresh $name '
          r'$alone'
          ' && echo $_answeredBy$index; rm -f '
          r'$alone; } &',
  ];
  final said = await _inContainer(
    session,
    '$_fresh${asks.join(' ')} wait; echo $_askedEach',
  );
  if (!said.stdout.contains(_askedEach)) throw _unasked(said);
  final answered = {
    for (final match in _answered.allMatches(said.stdout))
      int.parse(match.group(1)!),
  };
  return {
    for (final (index, resolver) in zone.resolvers.indexed)
      if (!answered.contains(index)) resolver,
  };
}

String _aloneZone(UpstreamResolver resolver, {required bool tls}) =>
    'forward-zone:\n'
    '   name: .\n'
    '   forward-tls-upstream: ${tls ? 'yes' : 'no'}\n'
    '   forward-addr: ${resolver.forwardAddr}\n';

const String _answeredBy = 'verqis_dns_answered=';
final RegExp _answered = RegExp(r'verqis_dns_answered=(\d+)');
const String _askedEach = 'verqis_dns=asked_each';

/// The first probe name the refusal list does not cover, as a covered one is
/// answered before upstream is asked. Null when it covers them all.
String? upstreamProbeName(Iterable<String> refused) {
  final zones = [for (final zone in refused) zone.toLowerCase()];
  for (final name in _probeCandidates) {
    if (!zones.any((zone) => name == zone || name.endsWith('.$zone'))) {
      return name;
    }
  }
  return null;
}

/// RFC 8914 needs EDNS, which `-D` sends. A drill too old to print the option
/// prints none.
const String _ede =
    '$_bounded'
    r'''ede() { code=$(bounded 3 drill -D "$1" @127.0.0.1 2>/dev/null'''
    r''' | sed -n 's/^; EDE: \([0-9][0-9]*\).*/\1/p' | head -n 1)'''
    r'''; [ -n "$code" ] && echo verqis_dns_ede=$code; }; ''';

final RegExp _edeCode = RegExp(r'verqis_dns_ede=(\d+)');

/// a.root-servers.net and k.root-servers.net, whose addresses have stood for
/// decades: a recursing resolver has no forward-addr to try instead.
const String _unconfirmed = 'verqis_dns=unconfirmed';

const String _rootA = '198.41.0.4';
const String _rootK = '193.0.14.129';

const List<String> _probeCandidates = [
  'example.com',
  'example.net',
  'example.org',
  'iana.org',
];

/// Moves the files of a resolver installed before [AmneziaDns.dataDirectory],
/// and its root forward-zone into [AmneziaDns.forwardDirectory]. Copied first
/// and removed last, so an interrupted move still starts.
Future<void> adoptEarlierDnsLayout(SshSession session) async {
  var forward = await session.readTextFromContainer(
    AmneziaDns.containerName,
    AmneziaDns.forwardFile,
  );
  if (forward.isEmpty) {
    await _recoverStopped(session);
    forward = await session.readTextFromContainer(
      AmneziaDns.containerName,
      AmneziaDns.forwardFile,
    );
  }
  if (_isCurrentLayout(forward)) return;

  const directory = AmneziaDns.configDirectory;
  const zones = '$directory/amnezia-zones.conf';
  const devices = '$directory/amnezia-devices.conf';
  const script =
      '$_linkLegacyData && $_includeLinked'
      ' && mkdir -p ${AmneziaDns.dataDirectory}'
      " && { grep -qxF '${AmneziaDns.includeLine}' ${AmneziaDns.forwardFile} ||"
      ' { { [ ! -f $zones ] || cp -p $zones ${AmneziaDns.zonesFile}; }'
      ' && { [ ! -f $devices ] || cp -p $devices ${AmneziaDns.devicesFile}; }'
      ' && sed -i'
      " -e '1i ${AmneziaDns.includeLine}'"
      r" -e '/^include: .*amnezia-\(zones\|devices\)\.conf/d'"
      ' ${AmneziaDns.forwardFile}'
      ' && rm -f $zones $devices; }; }'
      ' && $_adoptForwardZone && $_adoptEde';
  final adopted = await session.run(_underHostLock(_exec(script)));
  if (adopted.exitCode != 0) {
    throw containerMissingFailure(adopted.output, AmneziaDns.containerName) ??
        const ServerFailure(ServerFailureReason.dockerFailed);
  }
}

bool _isCurrentLayout(String forward) =>
    forward.contains(AmneziaDns.includeLine) &&
    forward.contains(AmneziaDns.forwardIncludeLine) &&
    forward.contains(AmneziaDns.edeLine);

/// Relative, so the link also holds in a helper started from the image.
const String _linkLegacyData =
    '{ [ -e ${AmneziaDns.dataDirectory} ] ||'
    ' [ ! -d ${AmneziaDns.legacyDataDirectory} ] ||'
    ' ln -s amnezia ${AmneziaDns.dataDirectory}; }';

/// The same files by the current path, which the recreated container mounts.
const String _includeLinked =
    "{ ! grep -qF '${AmneziaDns.legacyDataDirectory}/' ${AmneziaDns.forwardFile} ||"
    " sed -i 's#${AmneziaDns.legacyDataDirectory}/#${AmneziaDns.dataDirectory}/#g'"
    ' ${AmneziaDns.forwardFile}; }';

/// Takes effect with the next restart. An unbound that does not know the
/// option has the line taken out again and keeps answering without it.
const String _adoptEde =
    "{ grep -qxF '${AmneziaDns.edeLine}' ${AmneziaDns.forwardFile} ||"
    " { sed -i '1i ${AmneziaDns.edeLine}' ${AmneziaDns.forwardFile}"
    r' && "$(command -v unbound-checkconf || echo /opt/unbound/sbin/unbound-checkconf)"'
    ' ${AmneziaDns.mainFile} > /dev/null 2>&1'
    " || sed -i '/^${AmneziaDns.edeLine}\$/d' ${AmneziaDns.forwardFile}; }; }";

/// The root forward-zone ends the file in both images, the original's and the
/// port's. A move unbound would not start with is put back.
const String _adoptForwardZone =
    "{ grep -qxF '${AmneziaDns.forwardIncludeLine}' ${AmneziaDns.forwardFile} ||"
    ' { mkdir -p ${AmneziaDns.forwardDirectory}'
    ' && cp -p ${AmneziaDns.forwardFile} ${AmneziaDns.forwardFile}.adopt'
    ' && { [ -f ${AmneziaDns.upstreamFile} ] ||'
    r" sed -n '/^[[:space:]]*forward-zone:/,$p'"
    ' ${AmneziaDns.forwardFile} > ${AmneziaDns.upstreamFile}; }'
    r" && sed -i '/^[[:space:]]*forward-zone:/,$d'"
    ' ${AmneziaDns.forwardFile}'
    " && echo '${AmneziaDns.forwardIncludeLine}' >> ${AmneziaDns.forwardFile}"
    r' && "$(command -v unbound-checkconf || echo /opt/unbound/sbin/unbound-checkconf)"'
    ' ${AmneziaDns.mainFile} > /dev/null 2>&1'
    ' && rm -f ${AmneziaDns.forwardFile}.adopt'
    ' || { mv -f ${AmneziaDns.forwardFile}.adopt ${AmneziaDns.forwardFile}; false; }; }; }';
