import 'package:verqis_client/data/install/xray_user_marks.dart';
import 'package:flutter_test/flutter_test.dart';

List<Object?> _marks(List<Object?> clients) => [
  for (final client in clients)
    (client! as Map<String, Object?>)[xrayUserMarkKey],
];

void main() {
  group('marking the clients of an inbound', () {
    test('every client gets a mark from the bottom of the range', () {
      final clients = <Object?>[
        <String, Object?>{'id': 'a'},
        <String, Object?>{'id': 'b'},
      ];

      expect(markXrayUsers(clients), isTrue);
      expect(_marks(clients), [1000000000, 1000000001]);
    });

    test('a mark a client has is kept, and nothing is written', () {
      final clients = <Object?>[
        <String, Object?>{'id': 'a', 'fwmark': 1000000007},
      ];

      expect(markXrayUsers(clients), isFalse);
      expect(_marks(clients), [1000000007]);
    });

    test('a new client takes the lowest mark nobody holds', () {
      final clients = <Object?>[
        <String, Object?>{'id': 'a', 'fwmark': 1000000000},
        <String, Object?>{'id': 'b', 'fwmark': 1000000002},
        <String, Object?>{'id': 'c'},
      ];

      markXrayUsers(clients);

      expect(_marks(clients), [1000000000, 1000000002, 1000000001]);
    });

    test('a mark the core would not take is replaced', () {
      // The core refuses the whole inbound over a mark below the range or not a number.
      final clients = <Object?>[
        <String, Object?>{'id': 'a', 'fwmark': 42},
        <String, Object?>{'id': 'b', 'fwmark': '1000000005'},
      ];

      expect(markXrayUsers(clients), isTrue);
      expect(_marks(clients), [1000000000, 1000000001]);
    });

    test('a mark past what sockopt carries is replaced', () {
      final clients = <Object?>[
        <String, Object?>{'id': 'a', 'fwmark': 0x80000000},
      ];

      expect(markXrayUsers(clients), isTrue);
      expect(_marks(clients), [1000000000]);
    });

    test('two clients sharing a mark are told apart', () {
      final clients = <Object?>[
        <String, Object?>{'id': 'a', 'fwmark': 1000000000},
        <String, Object?>{'id': 'b', 'fwmark': 1000000000},
      ];

      markXrayUsers(clients);

      expect(_marks(clients), [1000000000, 1000000001]);
    });
  });

  group('routing each mark to its own outbound', () {
    Map<String, Object?> document({
      List<Object?> clients = const [],
      List<Object?> outbounds = const [],
      Object? routing,
    }) => {
      'inbounds': [
        {
          'settings': {'clients': clients},
        },
      ],
      'outbounds': outbounds,
      'routing': ?routing,
    };

    List<Map<String, Object?>> outboundsOf(Map<String, Object?> document) =>
        (document['outbounds']! as List).cast<Map<String, Object?>>();

    List<Map<String, Object?>> rulesOf(Map<String, Object?> document) =>
        ((document['routing']! as Map)['rules']! as List)
            .cast<Map<String, Object?>>();

    const freedom = <String, Object?>{
      'protocol': 'freedom',
      'settings': {
        'finalRules': [
          {'action': 'allow', 'port': '53'},
        ],
      },
    };

    test('a marked access gets an email, an outbound and a rule', () {
      final routed = document(
        clients: [
          <String, Object?>{'id': 'a', 'fwmark': 1000000000},
        ],
        outbounds: [freedom],
      );

      expect(routeXrayUserMarks(routed), isTrue);

      final client =
          ((routed['inbounds']! as List).single as Map)['settings'] as Map;
      expect((client['clients']! as List).single, {
        'id': 'a',
        'fwmark': 1000000000,
        'email': 'a',
      });
      expect(outboundsOf(routed), [
        freedom,
        {
          ...freedom,
          'tag': 'mark-1000000000',
          'streamSettings': {
            'sockopt': {'mark': 1000000000},
          },
        },
      ]);
      expect(rulesOf(routed), [
        {
          'user': ['a'],
          'outboundTag': 'mark-1000000000',
        },
      ]);
    });

    test('the outbounds share nothing with each other or the first', () {
      final base = {
        'protocol': 'freedom',
        'settings': {
          'finalRules': [
            {'action': 'allow', 'port': '53'},
          ],
        },
        'streamSettings': {
          'sockopt': {'tcpFastOpen': true},
        },
      };
      final routed = document(
        clients: [
          <String, Object?>{'id': 'a', 'fwmark': 1000000000},
          <String, Object?>{'id': 'b', 'fwmark': 1000000001},
        ],
        outbounds: [base],
      );
      routeXrayUserMarks(routed);

      final [first, second, third] = outboundsOf(routed);
      final rules = (second['settings']! as Map)['finalRules']! as List;
      (rules.single as Map)['port'] = '443';
      rules.add('more');

      expect((first['settings']! as Map)['finalRules'], [
        {'action': 'allow', 'port': '53'},
      ]);
      expect(third, {
        ...freedom,
        'tag': 'mark-1000000001',
        'streamSettings': {
          'sockopt': {'tcpFastOpen': true, 'mark': 1000000001},
        },
      });
    });

    test('an email the access already has is the one routed by', () {
      final routed = document(
        clients: [
          <String, Object?>{'id': 'a', 'email': 'a@x', 'fwmark': 1000000000},
        ],
        outbounds: [freedom],
      );

      routeXrayUserMarks(routed);

      expect(rulesOf(routed).single['user'], ['a@x']);
    });

    test('rules of the owner stay ahead, a gone access leaves none', () {
      const owner = {'protocol': 'bittorrent', 'outboundTag': 'block'};
      final routed = document(
        clients: [
          <String, Object?>{'id': 'b', 'fwmark': 1000000001},
        ],
        outbounds: [
          freedom,
          {'protocol': 'blackhole', 'tag': 'block'},
          {'protocol': 'freedom', 'tag': 'mark-1000000000'},
        ],
        routing: {
          'domainStrategy': 'AsIs',
          'rules': [
            owner,
            {
              'user': ['a'],
              'outboundTag': 'mark-1000000000',
            },
          ],
        },
      );

      routeXrayUserMarks(routed);

      expect(outboundsOf(routed).map((outbound) => outbound['tag']), [
        null,
        'block',
        'mark-1000000001',
      ]);
      expect(rulesOf(routed).map((rule) => rule['outboundTag']), [
        'block',
        'mark-1000000001',
      ]);
      expect((routed['routing']! as Map)['domainStrategy'], 'AsIs');
    });

    test('routed twice is routed once', () {
      final routed = document(
        clients: [
          <String, Object?>{'id': 'a', 'fwmark': 1000000000},
        ],
        outbounds: [freedom],
      );
      routeXrayUserMarks(routed);

      expect(routeXrayUserMarks(routed), isFalse);
    });

    test('without a freedom outbound nothing is routed', () {
      final routed = document(
        clients: [
          <String, Object?>{'id': 'a', 'email': 'a', 'fwmark': 1000000000},
        ],
      );

      expect(routeXrayUserMarks(routed), isFalse);
      expect(routed.containsKey('routing'), isFalse);
    });
  });
}
