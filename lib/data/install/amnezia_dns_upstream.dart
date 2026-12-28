import 'dart:io';

import 'package:meta/meta.dart';

@immutable
final class UpstreamResolver {
  const UpstreamResolver({
    required this.address,
    required this.port,
    this.tlsName,
  });

  final String address;
  final int port;

  /// What the certificate must be issued for. Without it unbound takes any.
  final String? tlsName;

  /// unbound's own form: the `@` keeps an IPv6 address apart from its port.
  String get forwardAddr =>
      '$address@$port${tlsName == null ? '' : '#$tlsName'}';

  @override
  bool operator ==(Object other) =>
      other is UpstreamResolver &&
      other.address == address &&
      other.port == port &&
      other.tlsName == tlsName;

  @override
  int get hashCode => Object.hash(address, port, tlsName);

  @override
  String toString() => forwardAddr;
}

@immutable
final class UpstreamZone {
  const UpstreamZone({required this.resolvers, required this.tls});

  final List<UpstreamResolver> resolvers;

  /// `forward-tls-upstream`, which holds for the whole zone.
  final bool tls;
}

enum UpstreamField { address, port, tlsName }

sealed class UpstreamInput {
  const UpstreamInput();
}

final class UpstreamAccepted extends UpstreamInput {
  const UpstreamAccepted(this.resolver);

  final UpstreamResolver resolver;

  @override
  bool operator ==(Object other) =>
      other is UpstreamAccepted && other.resolver == resolver;

  @override
  int get hashCode => resolver.hashCode;
}

final class UpstreamRejected extends UpstreamInput {
  const UpstreamRejected(this.field);

  final UpstreamField field;

  @override
  bool operator ==(Object other) =>
      other is UpstreamRejected && other.field == field;

  @override
  int get hashCode => field.hashCode;
}

/// A scoped IPv6 address names an interface of this device, not the server's.
UpstreamInput upstreamResolverOf(String address, String port, String tlsName) {
  final typed = address.trim().toLowerCase();
  if (typed.contains('%') || InternetAddress.tryParse(typed) == null) {
    return const UpstreamRejected(UpstreamField.address);
  }
  final number = _port.hasMatch(port.trim()) ? int.parse(port.trim()) : 0;
  if (number < 1 || number > 65535) {
    return const UpstreamRejected(UpstreamField.port);
  }
  final name = tlsName.trim().toLowerCase();
  if (name.isNotEmpty && !_isTlsName(name)) {
    return const UpstreamRejected(UpstreamField.tlsName);
  }
  return UpstreamAccepted(
    UpstreamResolver(
      address: typed,
      port: number,
      tlsName: name.isEmpty ? null : name,
    ),
  );
}

final RegExp _port = RegExp(r'^\d{1,5}$');

final RegExp _label = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$');

/// ASCII only: a certificate carries an internationalized name as punycode.
bool _isTlsName(String name) {
  if (name.length > 253) return false;
  final labels = name.split('.');
  return labels.length > 1 && labels.every(_label.hasMatch);
}

/// Null where no `forward-zone` stands for the root: recursion.
UpstreamZone? readUpstream(String text) {
  final lines = text.split('\n');
  final zone = _rootZone(lines);
  if (zone == null) return null;
  final tls = lines
      .sublist(zone.start, zone.end)
      .any((line) => _tlsOn.hasMatch(line));
  return UpstreamZone(
    tls: tls,
    resolvers: [
      for (final line in lines.sublist(zone.start, zone.end))
        if (_forwardAddr.firstMatch(line) case final match?)
          UpstreamResolver(
            address: match.group(2)!.toLowerCase(),
            port: int.tryParse(match.group(3) ?? '') ?? (tls ? 853 : 53),
            tlsName: match.group(4)?.toLowerCase(),
          ),
    ],
  );
}

/// Everything but the root zone's `forward-addr` lines stays as the owner
/// wrote it. The new ones stand where the first old one did. Null where there
/// is no root zone to write into.
String? withUpstream(String text, List<UpstreamResolver> resolvers) {
  final lines = text.split('\n');
  final zone = _rootZone(lines);
  if (zone == null) return null;
  final inZone = [
    for (var index = zone.start; index < zone.end; index++) index,
  ];
  final addresses = inZone.where(
    (index) => _forwardAddr.hasMatch(lines[index]),
  );
  final at = addresses.firstOrNull ?? zone.name + 1;
  final indent = _indent.stringMatch(lines[addresses.firstOrNull ?? zone.name]);
  final replaced = [
    for (final resolver in resolvers)
      '${indent ?? ''}forward-addr: ${resolver.forwardAddr}',
  ];
  final dropped = addresses.toSet();
  return [
    for (var index = 0; index < lines.length; index++) ...[
      if (index == at) ...replaced,
      if (!dropped.contains(index)) lines[index],
    ],
  ].join('\n');
}

/// A clause runs from its header to the next header. Options under it are
/// `key: value`, a header is a bare `key:`.
({int start, int end, int name})? _rootZone(List<String> lines) {
  for (var start = 0; start < lines.length; start++) {
    if (!_forwardZone.hasMatch(lines[start])) continue;
    var end = start + 1;
    while (end < lines.length && !_header.hasMatch(lines[end])) {
      end++;
    }
    for (var index = start + 1; index < end; index++) {
      if (_rootName.hasMatch(lines[index])) {
        return (start: start, end: end, name: index);
      }
    }
    start = end - 1;
  }
  return null;
}

final RegExp _header = RegExp(r'^\s*[a-z-]+:\s*(#.*)?$');
final RegExp _forwardZone = RegExp(r'^\s*forward-zone:\s*(#.*)?$');
final RegExp _rootName = RegExp(r'^\s*name:\s*("?)\.\1\s*(#.*)?$');
final RegExp _tlsOn = RegExp(
  r'^\s*forward-(tls|ssl)-upstream:\s*"?yes"?\s*(#.*)?$',
);
final RegExp _forwardAddr = RegExp(
  r'^\s*forward-addr:\s*("?)([^\s"@#]+)(?:@(\d+))?(?:#([^\s"#]+))?\1\s*(#.*)?$',
);
final RegExp _indent = RegExp(r'^\s*');
