// Raises a real tunnel through the installed service for a few seconds:
//   flutter test integration_test/tunnel_smoke_test.dart -d windows
// `AllowedIPs` is one private subnet, a catch-all would take the machine along.

import 'dart:io';

import 'package:verqis_client/core/poll.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

const String _address = '10.9.9.2';

const Map<String, Object?> _config = <String, Object?>{
  'protocol': 'awg',
  'description': 'smoke',
  'hostName': '203.0.113.10',
  'dns1': '1.1.1.1',
  'awg_config_data': <String, Object?>{
    'hostName': '203.0.113.10',
    'port': 51820,
    'client_ip': _address,
    'client_priv_key': 'gYh65aoeHjOPUQbLAZQnnJgHnd2ljBDuJNjekrDUn5Y=',
    'server_pub_key': 'MPp5aDTY9YkMw3qsx/V7pgV034uLTiFEMDZcuVoTeUM=',
    'allowed_ips': <String>['10.9.9.0/24'],
    'mtu': '1376',
    'persistent_keep_alive': '25',
    'Jc': '4',
    'Jmin': '40',
    'Jmax': '70',
    'S1': '0',
    'S2': '0',
    'H1': '1',
    'H2': '2',
    'H3': '3',
    'H4': '4',
  },
};

/// Creating an adapter can take tens of seconds.
const Duration _raising = Duration(seconds: 60);
const Duration _takingDown = Duration(seconds: 30);
const Duration _step = Duration(milliseconds: 250);

void main() {
  test('the service raises an adapter and takes it down', () async {
    final client = ServiceClient();
    addTearDown(client.dispose);
    final seen = <String>[];
    final errors = <ServiceNotification>[];
    client.notifications.listen((notification) {
      seen.add('${notification.method} ${notification.params}');
      if (notification.method == ServiceProtocol.notifyError) {
        errors.add(notification);
      }
    });
    await client.statuses
        .firstWhere((status) => status == ServiceStatus.ready)
        .timeout(
          const Duration(seconds: 5),
          onTimeout: () => fail('Install the service, it is ${client.status}'),
        );

    expect(
      await _stateOf(client),
      'disconnected',
      reason: 'a session is up, and this test would take it down',
    );
    expect(await _systemAdapter(), isNull, reason: 'left by an earlier run');

    String? adapter;
    try {
      await client.call(ServiceProtocol.methodStart, <String, Object?>{
        'config': _config,
      });
      // Nobody answers at a documentation address, so no handshake is awaited.
      await pollUntil(_raising, _step, () async {
        adapter = await _sessionAdapter(client);
        return errors.isNotEmpty ||
            (adapter != null && await _systemAdapter() == adapter);
      });
      expect(errors, isEmpty, reason: 'the service refused to raise it');
      expect(adapter, isNotNull, reason: 'the session never had an adapter');
      expect(await _systemAdapter(), adapter);
    } finally {
      await client.call(ServiceProtocol.methodStop);
      final gone = await pollUntil(
        _takingDown,
        _step,
        () async =>
            await _stateOf(client) == 'disconnected' &&
            await _sessionAdapter(client) == null &&
            await _systemAdapter() == null &&
            !(await _adaptersOf(client)).contains(adapter),
      );
      await _printed(client, seen);
      expect(
        gone,
        isTrue,
        reason:
            'left behind: session ${await _stateOf(client)}, '
            'adapter ${await _systemAdapter() ?? adapter}',
      );
    }
    expect(errors, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 3)));
}

Future<Object?> _stateOf(ServiceClient client) async =>
    (await client.call(ServiceProtocol.methodStatus))['state'];

/// The adapter the service names as its session's, null without one.
Future<String?> _sessionAdapter(ServiceClient client) async {
  final answer = await client.call(ServiceProtocol.methodDiagnostics);
  return switch (answer['tunnel']) {
    {'adapter': final String name} when name.isNotEmpty => name,
    _ => null,
  };
}

/// Every interface the service sees, a disconnected one included.
Future<List<String>> _adaptersOf(ServiceClient client) async {
  final answer = await client.call(ServiceProtocol.methodDiagnostics);
  return switch (answer['network']) {
    {'interfaces': final List<Object?> interfaces} => [
      for (final entry in interfaces)
        if (entry case {'name': final String name}) name,
    ],
    _ => fail('the service listed no interfaces'),
  };
}

/// The interface that holds the address of [_config], asked of the system past
/// the service, null without one.
Future<String?> _systemAdapter() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  return interfaces
      .where((entry) => entry.addresses.any((held) => held.address == _address))
      .firstOrNull
      ?.name;
}

Future<void> _printed(ServiceClient client, List<String> seen) async {
  final log = await client.call(ServiceProtocol.methodLog);
  final written = log['lines'];
  // ignore: avoid_print — this test exists to be read by a person.
  print(
    <String>[
      ...seen,
      '--- service log ---',
      if (written is List) ...written.map((line) => '$line'),
    ].join('\n'),
  );
}
