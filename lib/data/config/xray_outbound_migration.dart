import 'dart:math';

import 'json_read.dart';

/// Rewrites the outbounds the core still takes but warns about into the form
/// it builds them as, so an imported document starts without deprecations.
Map<String, Object?> withCurrentOutbounds(Map<String, Object?> document) {
  final outbounds = document['outbounds'];
  if (outbounds is! List<Object?>) return document;
  return <String, Object?>{
    ...document,
    'outbounds': <Object?>[
      for (final outbound in outbounds)
        if (outbound is Map<String, Object?>)
          switch (readString(outbound, 'protocol')?.toLowerCase()) {
            'blackhole' || 'block' => _blocking(outbound),
            'freedom' || 'direct' => _strategyInSockopt(outbound),
            _ => currentProxy(outbound),
          }
        else
          outbound,
    ],
  };
}

/// As `infra/conf` builds it: a block without delay that never logs, and no
/// transport, which the old outbound never used.
Map<String, Object?> _blocking(Map<String, Object?> outbound) {
  final response = readObject(readObject(outbound, 'settings'), 'response');
  final reply = switch (readString(response, 'type')?.toLowerCase()) {
    null || '' || 'none' => const <String, Object?>{'type': 'none'},
    'http' => const <String, Object?>{'type': 'http'},
    'custom' => <String, Object?>{
      'type': 'custom',
      'customResponseData': readString(response, 'customResponseData') ?? '',
    },
    // The core refuses it, and should say so about the document as written.
    _ => null,
  };
  if (reply == null) return outbound;
  return <String, Object?>{
    'protocol': 'freedom',
    'tag': ?outbound['tag'],
    'settings': <String, Object?>{
      'firewall': <Object?>[
        <String, Object?>{
          'action': 'block',
          'delay': 0,
          'logLevel': 'none',
          if (response.isNotEmpty) 'reply': reply,
        },
      ],
    },
  };
}

/// The outbound's own `targetStrategy` wins, then the settings' (where
/// `targetStrategy` shadows `domainStrategy`), and the winner replaces the
/// socket's, as the core does.
Map<String, Object?> _strategyInSockopt(Map<String, Object?> outbound) {
  final settings = readObject(outbound, 'settings');
  final own = readString(outbound, _targetStrategy);
  final written = readString(settings, _targetStrategy);
  final legacy = readString(settings, _domainStrategy);
  if (own == null && written == null && legacy == null) return outbound;

  final fromSettings = (written?.isNotEmpty ?? false) ? written : legacy;
  final strategy = [own, fromSettings].firstWhere(
    (candidate) => candidate != null && !_isAsIs(candidate),
    orElse: () => null,
  );
  final result = Map<String, Object?>.of(outbound)..remove(_targetStrategy);
  if (outbound.containsKey('settings')) {
    result['settings'] = Map<String, Object?>.of(settings)
      ..remove(_targetStrategy)
      ..remove(_domainStrategy);
  }
  if (strategy == null) return result;
  final stream = readObject(outbound, 'streamSettings');
  result['streamSettings'] = <String, Object?>{
    ...stream,
    'sockopt': <String, Object?>{
      ...readObject(stream, 'sockopt'),
      _domainStrategy: strategy,
    },
  };
  return result;
}

bool _isAsIs(String strategy) =>
    strategy.isEmpty || strategy.toLowerCase() == 'asis';

const String _targetStrategy = 'targetStrategy';
const String _domainStrategy = 'domainStrategy';

/// Where a proxy outbound kept its server before the core took it from the
/// settings themselves. Cores after November 2026 read only the flat form.
enum _Nesting {
  vnext('vnext', users: _Users.one),
  servers('servers', users: _Users.none),
  serversWithUsers('servers', users: _Users.atMostOne);

  const _Nesting(this.list, {required this.users});

  final String list;
  final _Users users;

  static _Nesting? of(Map<String, Object?> outbound) =>
      switch (readString(outbound, 'protocol')?.toLowerCase()) {
        'vless' || 'vmess' => vnext,
        'trojan' || 'shadowsocks' => servers,
        'socks' || 'http' => serversWithUsers,
        _ => null,
      };
}

enum _Users { none, one, atMostOne }

const String _users = 'users';
const Set<String> _endpointKeys = {'address', 'port'};

/// The fields a SOCKS or HTTP user carries. The rest of the settings, such as
/// HTTP's `headers`, stay where they are.
const Set<String> _accountKeys = {'user', 'pass', 'level', 'email'};

/// Every proxy outbound of [document] in the form cores after November 2026
/// read, or [document] itself when every one already was.
Map<String, Object?> withCurrentProxies(Map<String, Object?> document) =>
    _withOutbounds(document, currentProxy);

/// [outbound] with its one server in the settings and its Mux in
/// `settings.multiplex`. A server list holding more than one server or user is
/// left as it is, which [crowdedServerList] tells.
Map<String, Object?> currentProxy(Map<String, Object?> outbound) =>
    _renamedSessionKeys(
      _renamedMultiplex(_multiplexInSettings(_flatServer(outbound))),
    );

/// The names XHTTP gave the session fields until June 2026. The core ignores
/// them, and a server that moved them off the path does not answer.
const Map<String, String> _renamedSessionFields = <String, String>{
  'sessionPlacement': 'sessionIDPlacement',
  'sessionKey': 'sessionIDKey',
};

const List<String> _xhttpSettings = <String>[
  'xhttpSettings',
  'splithttpSettings',
];

Map<String, Object?> _renamedSessionKeys(Map<String, Object?> outbound) {
  final stream = readObject(outbound, 'streamSettings');
  Map<String, Object?> renamed(Map<String, Object?> settings) =>
      _renamedSessionFields.keys.any(settings.containsKey)
      ? <String, Object?>{
          for (final MapEntry(:key, :value) in settings.entries)
            if (_renamedSessionFields[key] case final String current) ...{
              if (!settings.containsKey(current)) current: value,
            } else
              key: value,
        }
      : settings;

  for (final section in _xhttpSettings) {
    final settings = readObject(stream, section);
    final extra = readObject(settings, 'extra');
    final top = renamed(settings);
    final nested = renamed(extra);
    if (identical(top, settings) && identical(nested, extra)) continue;
    return <String, Object?>{
      ...outbound,
      'streamSettings': <String, Object?>{
        ...stream,
        section: <String, Object?>{
          ...top,
          if (extra.isNotEmpty) 'extra': nested,
        },
      },
    };
  }
  return outbound;
}

Map<String, Object?> _flatServer(Map<String, Object?> outbound) {
  final nesting = _Nesting.of(outbound);
  final settings = outbound['settings'];
  if (nesting == null ||
      settings is! Map<String, Object?> ||
      !settings.containsKey(nesting.list)) {
    return outbound;
  }
  final rest = Map<String, Object?>.of(settings)..remove(nesting.list);
  // The core takes a flat address over the list.
  if (settings['address'] != null) {
    return <String, Object?>{...outbound, 'settings': rest};
  }
  final server = _single(settings[nesting.list]);
  if (server == null) return outbound;
  final Map<String, Object?> user;
  switch ((nesting.users, server[_users])) {
    case (_Users.none, _):
      user = const {};
    case (_Users.atMostOne, null):
      user = const {};
    case (_Users.atMostOne, final List<Object?> users) when users.isEmpty:
      user = const {};
    case (_, final users):
      final single = _single(users);
      if (single == null) return outbound;
      user = single;
  }
  return <String, Object?>{
    ...outbound,
    'settings': <String, Object?>{
      for (final key in _endpointKeys)
        if (server.containsKey(key)) key: server[key],
      for (final MapEntry(:key, :value) in server.entries)
        if (!_endpointKeys.contains(key) && key != _users) key: value,
      ...user,
      ...rest,
    },
  };
}

/// The list, `vnext`, `servers` or `users`, that keeps the first such outbound
/// of [document] from being flat: the core takes exactly one server, and one
/// user where it takes any.
String? crowdedServerList(Map<String, Object?> document) {
  for (final outbound in readObjectList(document, 'outbounds')) {
    final nesting = _Nesting.of(outbound);
    final settings = readObject(outbound, 'settings');
    if (nesting == null ||
        !settings.containsKey(nesting.list) ||
        settings['address'] != null) {
      continue;
    }
    final server = _single(settings[nesting.list]);
    if (server == null) return nesting.list;
    final users = server[_users];
    final crowded = switch (nesting.users) {
      _Users.none => false,
      _Users.one => _single(users) == null,
      _Users.atMostOne =>
        users is List<Object?> && users.isNotEmpty && _single(users) == null,
    };
    if (crowded) return _users;
  }
  return null;
}

/// The inverse of [withCurrentProxies], for whoever runs an older core: the
/// original reads its key's server out of `vnext` and Mux from the top.
Map<String, Object?> withLegacyProxies(Map<String, Object?> document) =>
    _withOutbounds(document, (outbound) => _nestedServer(_muxOnTop(outbound)));

Map<String, Object?> _nestedServer(Map<String, Object?> outbound) {
  final nesting = _Nesting.of(outbound);
  final settings = outbound['settings'];
  if (nesting == null ||
      settings is! Map<String, Object?> ||
      settings['address'] == null) {
    return outbound;
  }
  final server = <String, Object?>{
    for (final key in _endpointKeys)
      if (settings.containsKey(key)) key: settings[key],
  };
  final rest = <String, Object?>{};
  final user = <String, Object?>{};
  for (final MapEntry(:key, :value) in settings.entries) {
    if (_endpointKeys.contains(key)) continue;
    switch (nesting.users) {
      case _Users.none:
        server[key] = value;
      case _Users.one:
        user[key] = value;
      case _Users.atMostOne when _accountKeys.contains(key):
        user[key] = value;
      case _Users.atMostOne:
        rest[key] = value;
    }
  }
  final hasUser = switch (nesting.users) {
    _Users.none => false,
    _Users.one => true,
    _Users.atMostOne => user.containsKey('user'),
  };
  if (hasUser) server[_users] = <Object?>[user];
  return <String, Object?>{
    ...outbound,
    'settings': <String, Object?>{
      ...rest,
      nesting.list: <Object?>[server],
    },
  };
}

const String _mux = 'mux';
const String _multiplex = 'multiplex';
const String _maxInnerConns = 'maxInnerConns';
const String _xudpMaxInnerConns = 'xudpMaxInnerConns';

/// What the core called the limits of `settings.multiplex` until December
/// 2026. It passes them over now, which leaves the outbound without Mux.
const Map<String, String> _renamedLimits = <String, String>{
  'concurrency': _maxInnerConns,
  'xudpConcurrency': _xudpMaxInnerConns,
};

Map<String, Object?> _renamedMultiplex(Map<String, Object?> outbound) {
  final settings = outbound['settings'];
  if (settings is! Map<String, Object?>) return outbound;
  final multiplex = settings[_multiplex];
  if (multiplex is! Map<String, Object?> ||
      !_renamedLimits.keys.any(multiplex.containsKey)) {
    return outbound;
  }
  return <String, Object?>{
    ...outbound,
    'settings': <String, Object?>{
      ...settings,
      _multiplex: <String, Object?>{
        for (final MapEntry(:key, :value) in multiplex.entries)
          if (_renamedLimits[key] case final String renamed) ...{
            if (!multiplex.containsKey(renamed)) renamed: value,
          } else
            key: value,
      },
    },
  };
}

/// Only VLESS and VMess take Mux, elsewhere the core ignores it. Older cores
/// read an absent `concurrency` as 8 and a negative one as TCP past Mux.
Map<String, Object?> _multiplexInSettings(Map<String, Object?> outbound) {
  if (!outbound.containsKey(_mux)) return outbound;
  final mux = readObject(outbound, _mux);
  final rest = Map<String, Object?>.of(outbound)..remove(_mux);
  final settings = outbound['settings'];
  if (readBool(mux, 'enabled') != true ||
      !_takesMultiplex(outbound) ||
      settings is! Map<String, Object?> ||
      settings.containsKey(_multiplex)) {
    return rest;
  }
  final concurrency = readInt(mux, 'concurrency') ?? 0;
  return <String, Object?>{
    ...rest,
    'settings': <String, Object?>{
      ...settings,
      _multiplex: <String, Object?>{
        _maxInnerConns: concurrency == 0 ? 8 : max(concurrency, 0),
        // UDP kept past Mux has no form here and rides the TCP pool instead.
        _xudpMaxInnerConns: max(readInt(mux, 'xudpConcurrency') ?? 0, 0),
        'xudpProxyUDP443': ?readString(mux, 'xudpProxyUDP443'),
      },
    },
  };
}

Map<String, Object?> _muxOnTop(Map<String, Object?> outbound) {
  final settings = outbound['settings'];
  if (settings is! Map<String, Object?> || !settings.containsKey(_multiplex)) {
    return outbound;
  }
  final multiplex = readObject(settings, _multiplex);
  final concurrency = readInt(multiplex, _maxInnerConns) ?? 0;
  return <String, Object?>{
    ...outbound,
    'settings': Map<String, Object?>.of(settings)..remove(_multiplex),
    _mux: <String, Object?>{
      'enabled': true,
      'concurrency': concurrency > 0 ? concurrency : -1,
      'xudpConcurrency': readInt(multiplex, _xudpMaxInnerConns) ?? 0,
      'xudpProxyUDP443': ?readString(multiplex, 'xudpProxyUDP443'),
    },
  };
}

bool _takesMultiplex(Map<String, Object?> outbound) =>
    switch (readString(outbound, 'protocol')?.toLowerCase()) {
      'vless' || 'vmess' => true,
      _ => false,
    };

Map<String, Object?>? _single(Object? list) =>
    list is List<Object?> && list.length == 1
    ? switch (list.single) {
        final Map<String, Object?> entry => entry,
        _ => null,
      }
    : null;

/// [document] itself unless [rewrite] changed an outbound.
Map<String, Object?> _withOutbounds(
  Map<String, Object?> document,
  Map<String, Object?> Function(Map<String, Object?> outbound) rewrite,
) {
  final outbounds = document['outbounds'];
  if (outbounds is! List<Object?>) return document;
  var changed = false;
  final rewritten = <Object?>[];
  for (final outbound in outbounds) {
    final next = outbound is Map<String, Object?>
        ? rewrite(outbound)
        : outbound;
    changed |= !identical(next, outbound);
    rewritten.add(next);
  }
  return changed
      ? <String, Object?>{...document, 'outbounds': rewritten}
      : document;
}
