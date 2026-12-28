import 'dart:convert';

import 'package:cryptography/dart.dart';
import 'package:meta/meta.dart';

import '../config/json_read.dart';
import '../config/xray_routing.dart';

/// The loopback SOCKS5 port two engines of one process meet at when a chain
/// crosses families. Derived from both ends' secrets, so a rebuilt config is
/// the same config and no other application of the device can guess it.
@immutable
final class ChainDoor {
  const ChainDoor({
    required this.port,
    required this.user,
    required this.password,
  });

  factory ChainDoor.between(String entrySecret, String exitSecret) {
    final digest = const DartSha256()
        .hashSync(
          utf8.encode('verqis-chain\u0000$entrySecret\u0000$exitSecret'),
        )
        .bytes;
    return ChainDoor(
      port: _lowestPort + ((digest[0] << 8 | digest[1]) % _ports),
      user: 'verqis',
      password: base64Url.encode(digest.sublist(2, 26)),
    );
  }

  // Above the ephemeral ranges of Linux (32768) and Windows (49152) alike.
  static const int _lowestPort = 20000;
  static const int _ports = 10000;

  final int port;
  final String user;
  final String password;

  static const String loopback = '127.0.0.1';

  Map<String, Object?> toJson() => <String, Object?>{
    'port': port,
    'user': user,
    'password': password,
  };
}

const String _outbounds = 'outbounds';
const String _streamSettings = 'streamSettings';
const String _sockopt = 'sockopt';

/// The tag of the outbound an XRay exit dials its server through.
const String _chainDoorTag = 'chain-door';

/// An XRay entry for a WireGuard-family exit: the entry's own outbounds behind
/// one password SOCKS inbound that takes datagrams, and no rule of the
/// provider's in between, so nothing the exit sends leaves another way.
Map<String, Object?> xrayEntryDocument(
  Map<String, Object?> entry,
  ChainDoor door,
) => <String, Object?>{
  ...entry,
  'inbounds': <Map<String, Object?>>[
    <String, Object?>{
      'tag': 'chain-in',
      'listen': ChainDoor.loopback,
      'port': door.port,
      'protocol': 'socks',
      'settings': <String, Object?>{
        'auth': 'password',
        'accounts': <Map<String, Object?>>[
          <String, Object?>{'user': door.user, 'pass': door.password},
        ],
        'udp': true,
        'ip': ChainDoor.loopback,
      },
    },
  ],
  'routing': <String, Object?>{'domainStrategy': 'AsIs', 'rules': <Object?>[]},
};

/// [document] with an outbound into each WireGuard-family server whose door is
/// given, by the tag it is to have. The core finds the address of a name itself,
/// since that server resolves none.
Map<String, Object?> withServerDoors(
  Map<String, Object?> document,
  Map<String, ChainDoor> doors,
) => doors.isEmpty
    ? document
    : <String, Object?>{
        ...document,
        _outbounds: <Map<String, Object?>>[
          ...readObjectList(document, _outbounds),
          for (final MapEntry(key: tag, value: door) in doors.entries)
            <String, Object?>{..._into(door, tag), 'targetStrategy': 'UseIP'},
        ],
      };

Map<String, Object?> _into(ChainDoor door, String tag) => <String, Object?>{
  'tag': tag,
  'protocol': 'socks',
  'settings': <String, Object?>{
    'address': ChainDoor.loopback,
    'port': door.port,
    'user': door.user,
    'pass': door.password,
  },
};

/// XRay dialled through a WireGuard-family server: what leaves for its first
/// server goes through the door, which that server's engine opens inside its
/// tunnel. The first server is the chain's entry, else the only outbound.
Map<String, Object?> withChainDoor(Map<String, Object?> exit, ChainDoor door) {
  final outbounds = [
    for (final outbound in readObjectList(exit, _outbounds))
      if (outbound['tag'] != _chainDoorTag) Map<String, Object?>.of(outbound),
  ];
  if (outbounds.isEmpty) return exit;
  final entry = outbounds.indexWhere(
    (outbound) => outbound['tag'] == XrayTags.entry,
  );
  final dialling = entry < 0 ? 0 : entry;
  final first = outbounds[dialling];
  final stream = readObject(first, _streamSettings);
  outbounds[dialling] = <String, Object?>{
    ...first,
    _streamSettings: <String, Object?>{
      ...stream,
      _sockopt: <String, Object?>{
        ...readObject(stream, _sockopt),
        'dialerProxy': _chainDoorTag,
      },
    },
  };
  return <String, Object?>{
    ...exit,
    _outbounds: <Map<String, Object?>>[
      ...outbounds,
      _into(door, _chainDoorTag),
    ],
  };
}
