import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/diagnostics/platform_diagnostics.dart';
import 'package:verqis_client/domain/diagnostics/diagnostics_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('each platform fills the topics it has and no others', () {
    final desktop = parseServiceDiagnostics(const <String, Object?>{});
    final android = parseAndroidDiagnostics(const <String, Object?>{});

    expect(desktop.has(DiagnosticsTopic.splitTunnel), isTrue);
    expect(
      android.has(DiagnosticsTopic.splitTunnel),
      isFalse,
      reason: 'Android has no driver to report the state of',
    );
    expect(android.has(DiagnosticsTopic.killSwitch), isTrue);
    for (final topic in [DiagnosticsTopic.policy, DiagnosticsTopic.servers]) {
      expect(
        desktop.has(topic),
        isFalse,
        reason: 'the client owns ${topic.name}',
      );
      expect(
        android.has(topic),
        isFalse,
        reason: 'the client owns ${topic.name}',
      );
    }
  });

  test('the failures of a platform arrive named and counted', () {
    final lines = parseAndroidDiagnostics(const <String, Object?>{
      'failures': <String, Object?>{
        'total': 63,
        'kept': <Map<String, Object?>>[
          <String, Object?>{
            'atMillis': 1788017981000,
            'scope': 'widget',
            'kind': 'update.failed',
          },
        ],
      },
    }).lines(DiagnosticsTopic.failures);

    expect(lines.first, 'Android, 63 since it started, the last 1 kept');
    expect(lines.last, '2026-08-29 15:39:41 UTC  widget       update.failed');
  });

  test('a tunnel with no default route past it says so', () {
    final lines = parseServiceDiagnostics(const <String, Object?>{
      'tunnel': <String, Object?>{'adapter': 'Verqis', 'wayOut': <Object?>[]},
    }).lines(DiagnosticsTopic.tunnel);

    expect(lines, contains('Way out         none'));
    expect(
      parseServiceDiagnostics(const <String, Object?>{
        'tunnel': <String, Object?>{'adapter': 'Verqis'},
      }).lines(DiagnosticsTopic.tunnel).join('|'),
      isNot(contains('Way out')),
      reason: 'a service from before the field was never asked',
    );
    expect(
      parseServiceDiagnostics(const <String, Object?>{})
          .lines(DiagnosticsTopic.tunnel)
          .join('|'),
      isNot(contains('Way out')),
      reason: 'without an adapter the service does not look',
    );
  });

  test('a way out that could not be read is not one without a route', () {
    List<String> ways(Map<String, Object?> tunnel) =>
        parseServiceDiagnostics(<String, Object?>{'tunnel': tunnel})
            .lines(DiagnosticsTopic.tunnel)
            .where((line) => line.startsWith('Way'))
            .toList();

    expect(
      ways(const <String, Object?>{
        'adapter': 'Verqis',
        'wayOut': <Object?>[],
        'wayOutUnread': <String>['ipv4', 'ipv6'],
      }),
      [
        'Way out ipv4    the table could not be read',
        'Way out ipv6    the table could not be read',
      ],
    );
    expect(
      ways(const <String, Object?>{
        'adapter': 'Verqis',
        'wayOut': <Object?>[
          <String, Object?>{
            'family': 'ipv4',
            'index': 3,
            'interface': 'Wi-Fi',
            'metric': 25,
          },
        ],
        'wayOutUnread': <String>['ipv6'],
      }),
      [
        'Way out ipv4    #3 Wi-Fi, metric 25',
        'Way out ipv6    the table could not be read',
      ],
    );
  });

  test('a service that does not count the spare says nothing of it', () {
    expect(
      parseServiceDiagnostics(const <String, Object?>{
        'dns': <String, Object?>{'queries': 412},
      }).lines(DiagnosticsTopic.dns).join('|'),
      isNot(contains('By a spare')),
      reason: 'a zero would claim a first resolver that never failed',
    );
  });

  test('a session that runs no name machinery reads off, not unknown', () {
    final lines = parseServiceDiagnostics(const <String, Object?>{
      'dns': <String, Object?>{
        'guard': '',
        'nameRouting': '',
        'resolver': '',
        'transport': 'plain',
      },
    }).lines(DiagnosticsTopic.dns);

    expect(lines, contains('Guard           off'));
    expect(lines, contains('Name routing    off'));
    expect(lines, contains('Resolver        off'));
    expect(lines, contains('Transport used  plain'));
  });

  test('sessions are absent from a platform that keeps none', () {
    expect(parseServiceDiagnostics(const <String, Object?>{}).sessions, isNull);
    expect(
      parseAndroidDiagnostics(const <String, Object?>{'sessions': <Object?>[]})
          .sessions,
      isEmpty,
    );
  });

  test(
    'a service that keeps no record of programs or setups leaves them out',
    () {
      final lines = parseServiceDiagnostics(const <String, Object?>{
        'crashes': <String, Object?>{
          'programs': null,
          'panics': <String, Object?>{'count': 0},
          'stacks': <String, Object?>{'count': 0},
          'installs': null,
        },
      }).lines(DiagnosticsTopic.crashes);

      expect(lines, ['Service panics  none', 'Stack dumps     none']);
    },
  );

  test('a hang names its program and no module', () {
    final lines = parseServiceDiagnostics(const <String, Object?>{
      'crashes': <String, Object?>{
        'programs': [
          <String, Object?>{
            'atMillis': 0,
            'kind': 'hang',
            'program': 'verqis_client.exe',
            'version': '26.12.801.0',
          },
        ],
      },
    }).lines(DiagnosticsTopic.crashes);

    expect(
      lines[1],
      '  1970-01-01 00:00:00 UTC  hang verqis_client.exe 26.12.801.0',
    );
  });

  test('an older service brings no crash topic', () {
    expect(
      parseServiceDiagnostics(const <String, Object?>{})
          .has(DiagnosticsTopic.crashes),
      isFalse,
    );
  });

  test('a platform that broke nothing says none', () {
    expect(
      parseServiceDiagnostics(const <String, Object?>{})
          .lines(DiagnosticsTopic.failures),
      ['Service: none'],
    );
  });

  test('the driver is named by what can be done about it', () {
    String driver(Map<String, Object?> split) =>
        parseServiceDiagnostics(<String, Object?>{'splitTunnel': split})
            .lines(DiagnosticsTopic.splitTunnel)
            .first;

    expect(driver(const {}), contains('not installed'));
    expect(driver(const {'installed': true}), contains('passive'));
    expect(
      driver(const {'installed': true, 'active': true}),
      contains('carrying a policy'),
    );
    expect(
      driver(const {'installed': true, 'reason': 'original'}),
      contains('unusable: original'),
    );
  });

  test('a table that could not be read says so instead of standing empty', () {
    final answer = parseServiceDiagnostics(const <String, Object?>{
      'network': <String, Object?>{
        'connectivity': 'validated',
        'unavailable': <String>['routes'],
        'interfaces': <Object?>[
          <String, Object?>{'name': 'Wi-Fi', 'state': 'up', 'mtu': 1500},
        ],
      },
    });
    final lines = answer.lines(DiagnosticsTopic.network).join('|');

    expect(lines, contains('Adapters        1'));
    expect(lines, contains('Routes          the table could not be read'));
    expect(lines, contains('no address'));
  });

  test('always-on that nobody could look at is not reported as off', () {
    final never = parseAndroidDiagnostics(const <String, Object?>{})
        .lines(DiagnosticsTopic.killSwitch)
        .join('|');
    expect(never, contains('Always-on VPN   never observed'));

    final seen = parseAndroidDiagnostics(const <String, Object?>{
      'service': <String, Object?>{'alwaysOn': true, 'lockdown': false},
    }).lines(DiagnosticsTopic.killSwitch).join('|');
    expect(seen, contains('Always-on VPN   on'));
    expect(seen, contains('Lockdown        off'));
  });

  test('what holds the filters is named, not just whether a handle is', () {
    String heldBy(Map<String, Object?> killSwitch) =>
        parseServiceDiagnostics(<String, Object?>{'killSwitch': killSwitch})
            .lines(DiagnosticsTopic.killSwitch)
            .join('|');

    expect(
      heldBy(const <String, Object?>{'session': false, 'persistent': true}),
      contains('Held by         persistent objects'),
    );
    expect(
      heldBy(const <String, Object?>{'session': true}),
      contains('Held by         a WFP session'),
    );
    expect(heldBy(const <String, Object?>{}), contains('Held by         none'));
  });

  test('a route with no gateway is on-link rather than a route to nowhere', () {
    final lines = parseServiceDiagnostics(const <String, Object?>{
      'network': <String, Object?>{
        'routes': <Object?>[
          <String, Object?>{
            'destination': '10.8.1.2/32',
            'interface': 'Verqis',
            'metric': 0,
          },
        ],
      },
    }).lines(DiagnosticsTopic.network);

    expect(lines.last, contains('on-link'));
    expect(lines.last, isNot(contains('0.0.0.0')));
  });

  test('an adapter carries its index and no cell runs into the next', () {
    final lines = parseServiceDiagnostics(const <String, Object?>{
      'network': <String, Object?>{
        'interfaces': <Object?>[
          <String, Object?>{
            'name': 'Подключение по локальной сети* 6',
            'index': 15,
            'state': 'up',
            'mtu': 1500,
          },
        ],
        'routes': <Object?>[
          <String, Object?>{
            'destination': '2606:4700:110:821a:b253:3648:5af0:c1f8/128',
            'interface': 'Loopback Pseudo-Interface 1',
            'metric': 256,
          },
        ],
      },
    }).lines(DiagnosticsTopic.network).join('|');

    expect(lines, contains('сети* 6 #15  up'));
    expect(lines, contains('/128 on-link'));
    expect(lines, contains('Interface 1 metric 256'));
  });

  test(
    'the tunnels that take the traffic are named where the platform asks',
    () {
      final desktop = parseServiceDiagnostics(const <String, Object?>{
        'network': <String, Object?>{
          'foreignTunnels': <Object?>[
            <String, Object?>{
              'name': 'CloudflareWARP',
              'description': 'Cloudflare WARP Interface Tunnel',
              'families': <String>['ipv4', 'ipv6'],
            },
          ],
          'loopbackResolvers': <String>['Ethernet 2', 'Radmin VPN'],
        },
      }).lines(DiagnosticsTopic.network).join('|');

      expect(desktop, contains('Other tunnels   1'));
      expect(
        desktop,
        contains(
          '  CloudflareWARP        ipv4, ipv6  (Cloudflare WARP Interface Tunnel)',
        ),
      );
      expect(desktop, contains('Loopback DNS    Ethernet 2, Radmin VPN'));

      final clean = parseServiceDiagnostics(const <String, Object?>{
        'network': <String, Object?>{
          'foreignTunnels': <Object?>[],
          'loopbackResolvers': <String>[],
        },
      }).lines(DiagnosticsTopic.network).join('|');
      expect(clean, contains('Other tunnels   none'));
      expect(clean, contains('Loopback DNS    none'));

      final phone = parseAndroidDiagnostics(const <String, Object?>{})
          .lines(DiagnosticsTopic.network)
          .join('|');
      expect(phone, isNot(contains('Other tunnels')));
    },
  );

  /// Written by the service's contract test, skipped without that repository.
  const service = '../verqis-service/internal/rpc/testdata';
  const contract = '$service/diagnostics.json';
  final noService = File(contract).existsSync()
      ? false
      : 'no service beside this repository';
  PlatformDiagnostics written(String path) => parseServiceDiagnostics(
    jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>,
  );

  test('the history of the protection is told move by move', () {
    final lines = parseServiceDiagnostics(<String, Object?>{
      'killSwitch': <String, Object?>{
        'history': <Map<String, Object?>>[
          for (final (index, (cause, state, tunnel)) in const [
            ('start', 'blocking', false),
            ('tunnel_up', 'tunnel', true),
            ('lifted', 'off', false),
            ('returned', 'failed', false),
            ('lifted_for_pause', 'off', false),
            ('lifted_for_stop', 'off', false),
          ].indexed)
            <String, Object?>{
              'atMillis': 1788017000000 + index * 1000,
              'cause': cause,
              'mode': state == 'off' ? 'off' : 'strict',
              'state': state,
              'tunnel': tunnel,
            },
        ],
      },
    }).lines(DiagnosticsTopic.killSwitch);

    expect(lines.skip(lines.indexOf('Protection:') + 1), [
      '  2026-08-29 15:23:20 UTC  closed, no tunnel, mode strict  '
          '(the service started)',
      '  2026-08-29 15:23:21 UTC  closed by the tunnel itself, mode strict  '
          '(the tunnel came up)',
      '  2026-08-29 15:23:22 UTC  open, mode off  '
          '(opened for a pause or a stop)',
      '  2026-08-29 15:23:23 UTC  open, the filters did not go in, '
          'mode strict  (the lifted mode came back)',
      '  2026-08-29 15:23:24 UTC  open, mode off  (opened for a pause)',
      '  2026-08-29 15:23:25 UTC  open, mode off  (opened for a stop)',
    ]);
  });

  test('what the service writes reaches the snapshot', () {
    final answer = written(contract);

    expect(answer.lines(DiagnosticsTopic.versions), [
      'Service         1.4.0',
      'Protocol        26',
      'System          10.0.26200',
      'Machine         arm64',
      'Service build   arm64',
    ]);
    expect(answer.lines(DiagnosticsTopic.service), [
      'State           running',
      'Start type      automatic',
      'Uptime          01:02:03',
    ]);
    expect(answer.lines(DiagnosticsTopic.tunnel), [
      'State           connected',
      'Protocol        awg',
      'Session         00:01:01',
      'Adapter         Verqis',
      'Adapter MTU     1376',
      'Way out ipv4    #3 Radmin VPN, metric 9281',
      'Way out ipv6    the table could not be read',
      'Handshakes      7, widest gap 00:02:12',
      'Gathered        across a change of session',
    ]);
    expect(answer.lines(DiagnosticsTopic.killSwitch), [
      'Filters         tunnel',
      'Filter count    14',
      'Held by         persistent objects',
      'Short of        the boot-time set, retrying',
      'Let through     3',
      'Confirmed       00:03:00 ago',
      'Unread checks   2',
      'Invisible       active, 12 filters, 10 networks, 1 port open',
      'Protection:',
      '  earlier moves are not kept',
      '  2026-08-29 15:31:40 UTC  closed between sessions, chosen programs only, '
          'short of the boot-time set, retrying, mode strict  '
          '(the tunnel went down)',
    ]);
    expect(answer.lines(DiagnosticsTopic.dns), [
      'Guard           active',
      'Name routing    active',
      'Resolver        active',
      'Resolvers       1.1.1.1, 1.0.0.1',
      'Transport used  tls',
      'Queries         412',
      'By a spare      17',
      'Name routes     9 now, 31 at most',
      'Refused names   6',
      'Shared address  2',
      'Slowest change  42 ms',
      'Unrouted        1 now, 4 this session',
    ]);
    expect(answer.lines(DiagnosticsTopic.splitTunnel), [
      'Driver          unusable: mullvad',
      'Driver mode     exclude',
      'Chosen          4',
      'Carried         2',
      'Blocked apps    2 programs, 37 packets refused',
    ]);
    expect(answer.lines(DiagnosticsTopic.network), [
      'Reachability    validated',
      'Other tunnels   1',
      '  CloudflareWARP        ipv4  (Cloudflare WARP Interface Tunnel)',
      'Loopback DNS    Radmin VPN',
      'Adapters        1',
      '  Wi-Fi                 #15  up      mtu 1500  192.168.1.20/24  '
          'dns 192.168.1.1  (Intel(R) Wi-Fi 6E AX211 160MHz)',
      'Routes          the table could not be read',
      '  0.0.0.0/0             via 192.168.1.1     Wi-Fi               '
          'metric 25',
      'Not taken back  2 of ours, retried',
    ]);
    expect(answer.lines(DiagnosticsTopic.failures), [
      'Service, 5 since it started, the last 1 kept',
      '2026-08-29 15:39:41 UTC  killswitch   filter.failed',
    ]);
    expect(answer.lines(DiagnosticsTopic.crashes), [
      'Programs        1 in 30 days',
      '  2025-12-10 22:04:00 UTC  crash verqis_client.exe 26.12.801.0 '
          'in flutter_windows.dll c0000005 at 00000000002f1a4c',
      'Service panics  1, the last 2025-12-11 10:50:00 UTC: '
          'panic in verqis-service/internal/wgconf.parsePeer',
      'Stack dumps     2, the last 2025-12-11 09:15:30 UTC',
      'Service setups  1 kept',
      '  2025-12-10 12:07:11 UTC  Install 26.12.801: '
          'failed 0x80070643 in VerqisPackage',
    ]);
    final session = answer.sessions!.single;
    expect(session.serverId, 'c41f9a');
    expect(session.container, 'amnezia-awg');
    expect(session.protocol, 'awg');
    expect(session.startedAt, DateTime.utc(2026, 8, 29, 15, 23, 20));
    expect(session.duration, const Duration(hours: 1));
    expect(session.connected, isTrue);
    expect(session.receivedBytes, 1048576);
    expect(session.sentBytes, 65536);
    expect(session.end, 'failed');
    expect(session.failure, 'adapter_failed');
    expect(session.failureStage, 'engine_exited');
    expect(session.systemError, 1072);
    expect(session.engineExit, 3);
  }, skip: noService);

  test('what those two fields hide reaches the snapshot too', () {
    final answer = written('$service/diagnostics_unshadowed.json');

    expect(
      answer.lines(DiagnosticsTopic.splitTunnel).first,
      'Driver          installed, carrying a policy',
    );
    expect(
      answer.lines(DiagnosticsTopic.killSwitch),
      contains('Held by         a WFP session'),
    );
  }, skip: noService);
}
