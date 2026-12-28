import 'json_read.dart';

const String _routing = 'routing';
const String _balancers = 'balancers';
const String _balancerTag = 'balancerTag';
const String _fallbackTag = 'fallbackTag';
const String _tag = 'tag';
const String _outbounds = 'outbounds';
const String _observatory = 'observatory';
const String _burstObservatory = 'burstObservatory';

/// The tag an outbound to the server gets where the document gave none.
const String xrayProxyTag = 'proxy';

/// A provider's probe every few seconds wakes the modem for each candidate.
const Duration _xrayObservatoryFloor = Duration(minutes: 1);

/// The balancer a rule routes to, or else the first one. Null without one.
String? xrayBalancerTagOf(Map<String, Object?> document) {
  final routing = readObject(document, _routing);
  final balancers = readObjectList(routing, _balancers);
  if (balancers.isEmpty) return null;
  return readObjectList(
        routing,
        'rules',
      ).map((rule) => readString(rule, _balancerTag)).nonNulls.firstOrNull ??
      readString(balancers.first, _tag);
}

/// Everything goes to [xrayBalancerTagOf]: the author's other rules are
/// dropped, as session rules are this device's. Without a balancer only an
/// observatory goes, which nothing would read.
Map<String, Object?> withBalancerOnly(Map<String, Object?> document) {
  final tag = xrayBalancerTagOf(document);
  if (tag == null) {
    return <String, Object?>{
      for (final MapEntry(:key, :value) in document.entries)
        if (key != _observatory && key != _burstObservatory) key: value,
    };
  }
  final balancer = readObjectList(
    readObject(document, _routing),
    _balancers,
  ).where((candidate) => readString(candidate, _tag) == tag).firstOrNull;
  final result = <String, Object?>{
    ...document,
    _routing: <String, Object?>{
      _balancers: <Object?>[?balancer],
      'rules': <Object?>[
        <String, Object?>{'network': 'tcp,udp', _balancerTag: tag},
      ],
    },
  };
  if (document[_observatory] case final Map<String, Object?> observatory) {
    result[_observatory] = _withFloor(observatory, 'probeInterval');
  }
  if (document[_burstObservatory] case final Map<String, Object?> burst) {
    final ping = readObject(burst, 'pingConfig');
    result[_burstObservatory] = <String, Object?>{
      ...burst,
      if (ping.isNotEmpty) 'pingConfig': _withFloor(ping, 'interval'),
    };
  }
  return result;
}

/// [document] whose balancer stays in the tunnel without a pick: before the
/// first measurement and with every server down the core takes the fallback,
/// else the first outbound, and either may be the direct one.
Map<String, Object?> withBalancerInTunnel(Map<String, Object?> document) {
  final balancerTag = xrayBalancerTagOf(document);
  if (balancerTag == null) return document;
  final outbounds = readObjectList(document, _outbounds);
  final routing = readObject(document, _routing);
  final server = xrayBalancerCandidates(document).firstOrNull;
  if (server == null) return document;
  final direct = {
    for (final outbound in outbounds)
      if (readString(outbound, 'protocol')?.toLowerCase() == 'freedom')
        ?readString(outbound, _tag),
  };

  Map<String, Object?> kept(Map<String, Object?> balancer) => <String, Object?>{
    ...balancer,
    'selector': [
      for (final outbound in _selectedBy(balancer, outbounds))
        if (reachesAServer(outbound)) outbound[_tag],
    ],
    if (direct.contains(readString(balancer, _fallbackTag)))
      _fallbackTag: server[_tag],
  };

  return <String, Object?>{
    ...document,
    _outbounds: <Object?>[
      if (reachesAServer(outbounds.first))
        ...outbounds
      else ...[
        server,
        ...outbounds.where((outbound) => !identical(outbound, server)),
      ],
    ],
    _routing: <String, Object?>{
      ...routing,
      _balancers: <Object?>[
        for (final balancer in readObjectList(routing, _balancers))
          readString(balancer, _tag) == balancerTag ? kept(balancer) : balancer,
      ],
    },
  };
}

/// A selector entry is a tag prefix, as the core reads it, and an empty one
/// covers every tag.
Iterable<Map<String, Object?>> _selectedBy(
  Map<String, Object?> balancer,
  List<Map<String, Object?>> outbounds,
) {
  final selector = switch (balancer['selector']) {
    final List<Object?> entries => entries.whereType<String>().toList(),
    _ => const <String>[],
  };
  return outbounds.where(
    (outbound) => switch (readString(outbound, _tag)) {
      final String tag => selector.any(tag.startsWith),
      null => false,
    },
  );
}

/// The servers [xrayBalancerTagOf] picks among and its fallback, in the
/// document's order, empty without a balancer.
List<Map<String, Object?>> xrayBalancerCandidates(
  Map<String, Object?> document,
) {
  final tag = xrayBalancerTagOf(document);
  final balancer = readObjectList(
    readObject(document, _routing),
    _balancers,
  ).where((candidate) => readString(candidate, _tag) == tag).firstOrNull;
  if (balancer == null) return const [];
  final outbounds = readObjectList(document, _outbounds);
  final selected = _selectedBy(balancer, outbounds).toSet();
  final fallback = readString(balancer, _fallbackTag);
  return [
    for (final outbound in outbounds)
      if (reachesAServer(outbound) &&
          (selected.contains(outbound) ||
              fallback != null && readString(outbound, _tag) == fallback))
        outbound,
  ];
}

/// Where a session's document sends what enters its tunnel: [tag] names a
/// balancer or an outbound, [outbounds] are the ones that may carry it.
typedef XrayTunnel = ({String tag, bool balanced, List<String> outbounds});

/// The balancer, or else the first outbound that reaches a server. A selector's
/// outbound is never it, so this is asked before they are laid.
XrayTunnel xrayTunnelOf(Map<String, Object?> document) {
  if (xrayBalancerTagOf(document) case final String tag) {
    return (
      tag: tag,
      balanced: true,
      outbounds: [
        for (final candidate in xrayBalancerCandidates(document))
          ?readString(candidate, _tag),
      ],
    );
  }
  final outbound = xrayServerOutbound(document);
  final tag =
      (outbound == null ? null : readString(outbound, _tag)) ?? xrayProxyTag;
  return (tag: tag, balanced: false, outbounds: [tag]);
}

/// The outbound a document without a balancer enters its server by.
Map<String, Object?>? xrayServerOutbound(Map<String, Object?> document) {
  final outbounds = readObjectList(document, _outbounds);
  return outbounds.isEmpty ? null : outbounds[_tunnelIndex(outbounds)];
}

/// [document] with a tag on the outbound [xrayTunnelOf] names.
Map<String, Object?> withNamedTunnel(Map<String, Object?> document) {
  final outbounds = readObjectList(document, _outbounds);
  if (outbounds.isEmpty) return document;
  final index = _tunnelIndex(outbounds);
  if (readString(outbounds[index], _tag) != null) return document;
  return <String, Object?>{
    ...document,
    _outbounds: [...outbounds]
      ..[index] = <String, Object?>{...outbounds[index], _tag: xrayProxyTag},
  };
}

int _tunnelIndex(List<Map<String, Object?>> outbounds) {
  final index = outbounds.indexWhere(reachesAServer);
  return index < 0 ? 0 : index;
}

/// False for an outbound that ends on this device or in the network under the
/// tunnel.
bool reachesAServer(Map<String, Object?> outbound) =>
    !_localProtocols.contains(readString(outbound, 'protocol')?.toLowerCase());

const Set<String?> _localProtocols = {
  'freedom',
  'blackhole',
  'dns',
  'loopback',
};

Map<String, Object?> _withFloor(Map<String, Object?> settings, String key) {
  final interval = goDuration(readString(settings, key));
  if (interval == null || interval >= _xrayObservatoryFloor) return settings;
  return <String, Object?>{
    ...settings,
    key: '${_xrayObservatoryFloor.inSeconds}s',
  };
}

/// Go's `time.ParseDuration` for what a config writes: `90s`, `1m30s`, `500ms`.
Duration? goDuration(String? text) {
  if (text == null || text.isEmpty) return null;
  final parts = RegExp(r'(\d+(?:\.\d+)?)(ns|us|µs|ms|s|m|h)');
  var micros = 0.0;
  var consumed = 0;
  for (final match in parts.allMatches(text)) {
    if (match.start != consumed) return null;
    consumed = match.end;
    final value = double.tryParse(match[1] ?? '');
    if (value == null) return null;
    micros +=
        value *
        switch (match[2]) {
          'ns' => 0.001,
          'us' || 'µs' => 1,
          'ms' => 1000,
          's' => 1000000,
          'm' => 60000000,
          _ => 3600000000,
        };
  }
  if (consumed != text.length) return null;
  return Duration(microseconds: micros.round());
}
