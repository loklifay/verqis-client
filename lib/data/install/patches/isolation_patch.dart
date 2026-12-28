import 'dart:io';

import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/json_read.dart';
import '../iptables_rules.dart';
import '../server_patch.dart';

/// Keeps one access from seeing the others through `FORWARD` rules between
/// peers, which unlike a subnet of its own needs no reissued configs.
final class IsolationPatch implements ServerPatch {
  const IsolationPatch();

  static const String tag = 'verqis-isolate';

  static const String addressesKey = 'addresses';

  @override
  ServerPatchId get id => ServerPatchId.isolation;

  @override
  PatchControl get control => PatchControl.elsewhere;

  @override
  Set<DockerContainer> get containers => DockerContainer.wireGuardFamily;

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async =>
      const PatchPrecheck.ready();

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final addresses = decodeIsolatedAddresses(context.settings);
    if (addresses.isEmpty || context.tunnelInterface.isEmpty) {
      await remove(context);
      return const PatchApplication();
    }

    return PatchApplication(
      settings: encodeIsolatedAddresses(addresses),
      containerHook: _containerHook(
        context.containerName,
        context.tunnelInterface,
        addresses,
      ),
    );
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.runScriptInContainer(
      context.containerName,
      '#!/bin/sh\n${_dropAll(context.containerName)}',
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final addresses = decodeIsolatedAddresses(context.settings);
    if (addresses.isEmpty) return ServerPatchState.absent;

    final rules = await context.session.run(
      'sudo docker exec -i ${context.containerName} '
      'iptables -S FORWARD 2>/dev/null',
    );
    if (rules.stdout.trim().isEmpty) return ServerPatchState.unknown;

    final rules6 = addresses.any(_isIpv6)
        ? await context.session.run(
            'sudo docker exec -i ${context.containerName} '
            'ip6tables -S FORWARD 2>/dev/null',
          )
        : null;
    for (final address in addresses) {
      final family = _isIpv6(address) ? rules6 : rules;
      if (!hasTaggedRule(
        family?.stdout ?? '',
        tag,
        context.containerName,
        suffix: _tagSuffix(address),
      )) {
        return ServerPatchState.absent;
      }
    }
    return ServerPatchState.applied;
  }

  static bool _isIpv6(String address) => address.contains(':');

  /// Terminated, since `10.8.1.5` is a prefix of `10.8.1.55`. The colon ends
  /// no IPv6 address, so that one is bracketed.
  static String _tagSuffix(String address) =>
      _isIpv6(address) ? '[$address]:' : '$address:';

  /// Inserted ahead of the accept rules of the stock `start.sh` and the IPv6
  /// patch. Both directions, as some traffic needs no reply.
  static String _containerHook(
    String container,
    String tunnelInterface,
    List<String> addresses,
  ) {
    final buffer = StringBuffer()
      ..writeln('#!/bin/sh')
      ..writeln('# Written by the Verqis client: the access isolation patch,')
      ..writeln('# re-applied at every start.')
      ..writeln()
      ..write(_dropAll(container))
      ..writeln();

    void cut(String binary, Iterable<String> family) {
      for (final address in family) {
        final tagged = '$tag:$container:${_tagSuffix(address)}';
        for (final side in const ['-s', '-d']) {
          buffer.writeln(
            '$binary -I FORWARD 1 -i $tunnelInterface -o $tunnelInterface '
            '$side $address -m comment --comment "$tagged" -j DROP',
          );
        }
      }
    }

    cut('iptables', addresses.where((address) => !_isIpv6(address)));
    final second = addresses.where(_isIpv6);
    if (second.isNotEmpty) {
      buffer.writeln('command -v ip6tables > /dev/null 2>&1 || exit 0');
      cut('ip6tables', second);
    }
    return buffer.toString();
  }

  static String _dropAll(String container) =>
      '''
$dropTaggedHelper
$dropTagged6Helper
${dropTaggedRules('filter', 'FORWARD', tag, container)}
${dropTaggedRules('filter', 'FORWARD', tag, container, secondFamily: true)}
''';
}

/// Drops anything that is not an address: it ends up in an `iptables` argument.
List<String> decodeIsolatedAddresses(Map<String, Object?> settings) => [
  for (final entry in readStringList(settings, IsolationPatch.addressesKey))
    if (InternetAddress.tryParse(entry) != null) entry,
];

Map<String, Object?> encodeIsolatedAddresses(Iterable<String> addresses) => {
  IsolationPatch.addressesKey: [
    for (final address in addresses)
      if (InternetAddress.tryParse(address) != null) address,
  ],
};
