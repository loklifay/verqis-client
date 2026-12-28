import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/desktop/leak_probe.dart';
import 'package:verqis_client/data/diagnostics/network_check.dart';
import 'package:verqis_client/data/diagnostics/network_check_runner.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';

const String _first = '172.29.172.254';
const String _second = '9.9.9.9';

/// Answers each question by its resolver and transport, and keeps them all.
final class _Resolvers {
  _Resolvers({this.stream, this.datagram = const {}});

  final bool? stream;
  final Map<String, bool?> datagram;
  final List<String> asked = [];

  Future<bool?> ask(String address, {required bool datagram}) async {
    asked.add('$address ${datagram ? 'udp' : 'tcp'}');
    return datagram ? this.datagram[address] : stream;
  }
}

Future<UdpCheck?> _udpOf({bool connected = true, _Resolvers? resolvers}) async {
  final check = await runNetworkCheck(
    NetworkCheckSources(
      connected: connected,
      policy: TrafficPolicy(),
      proxyMode: false,
      server: null,
      ipv6Past: false,
      routerKeepsStun: false,
      sample: () => const TunnelStatistics(),
      chained: false,
      window: const Duration(minutes: 3),
      udp: resolvers == null
          ? null
          : UdpAsker(resolvers: const [_first, _second], ask: resolvers.ask),
    ),
    now: DateTime.utc(2026, 11, 14),
  );
  return check.udp;
}

final InternetAddress _server = InternetAddress('203.0.113.5');
const String _subnet = '192.168.0.0/24';
final Uplink _wifi = (name: 'wlan0', address: InternetAddress('192.168.0.62'));

/// Answers every probe alike and keeps whom it was asked to reach, from where.
final class _Probe {
  _Probe(this.outcome);

  final LeakProbeOutcome outcome;
  final List<String> sent = [];

  Future<LeakProbeOutcome> call(InternetAddress server, Uplink uplink) async {
    sent.add('${server.address} from ${uplink.name}');
    return outcome;
  }
}

Future<KillSwitchCheck?> _killSwitchOf({
  KillSwitchMode mode = KillSwitchMode.soft,
  bool connected = true,
  bool proxyMode = false,
  InternetAddress? server,
  String? subnet = _subnet,
  Uplink? uplink,
  _Probe? probe,
  bool adaptersUnlisted = false,
}) async {
  final check = await runNetworkCheck(
    NetworkCheckSources(
      connected: connected,
      policy: TrafficPolicy(killSwitch: mode),
      proxyMode: proxyMode,
      server: null,
      ipv6Past: false,
      routerKeepsStun: false,
      sample: () => const TunnelStatistics(),
      chained: false,
      window: const Duration(minutes: 3),
      killSwitch: probe == null
          ? null
          : KillSwitchAsker(
              server: server ?? _server,
              subnet: subnet,
              probe: probe.call,
              uplink: (asked) async {
                if (adaptersUnlisted) {
                  throw const SocketException('The adapters were not listed');
                }
                return asked == _subnet ? uplink ?? _wifi : null;
              },
            ),
    ),
    now: DateTime.utc(2026, 11, 15),
  );
  return check.killSwitch;
}

void main() {
  group('the kill switch', () {
    test(
      'holds where the machine refused every request to the server',
      () async {
        final probe = _Probe(LeakProbeOutcome.refused);

        expect(await _killSwitchOf(probe: probe), KillSwitchCheck.holds);
        expect(probe.sent, ['203.0.113.5 from wlan0']);
      },
    );

    test('leaks where a request past the tunnel was answered', () async {
      expect(
        await _killSwitchOf(probe: _Probe(LeakProbeOutcome.left)),
        KillSwitchCheck.leaks,
      );
      expect(
        await _killSwitchOf(probe: _Probe(LeakProbeOutcome.unanswered)),
        KillSwitchCheck.unanswered,
      );
      expect(
        await _killSwitchOf(probe: _Probe(LeakProbeOutcome.unavailable)),
        KillSwitchCheck.notAsked,
      );
    });

    test('sends nothing while it is off, down or in the proxy mode', () async {
      final probe = _Probe(LeakProbeOutcome.left);

      expect(
        await _killSwitchOf(mode: KillSwitchMode.off, probe: probe),
        KillSwitchCheck.off,
      );
      expect(
        await _killSwitchOf(connected: false, probe: probe),
        KillSwitchCheck.noSession,
      );
      expect(
        await _killSwitchOf(proxyMode: true, probe: probe),
        KillSwitchCheck.proxyMode,
      );
      expect(
        await _killSwitchOf(subnet: '10.0.0.0/8', probe: probe),
        KillSwitchCheck.notAsked,
      );
      expect(probe.sent, isEmpty);
    });

    test('is not asked where the adapters could not be listed', () async {
      final probe = _Probe(LeakProbeOutcome.left);

      expect(
        await _killSwitchOf(probe: probe, adaptersUnlisted: true),
        KillSwitchCheck.notAsked,
      );
      expect(probe.sent, isEmpty);
    });

    test('has no line where the platform keeps it', () async {
      expect(await _killSwitchOf(), KillSwitchCheck.unsupported);
    });
  });

  group('UDP through the server', () {
    test(
      'is carried when either resolver of the session answers a datagram',
      () async {
        final resolvers = _Resolvers(
          stream: true,
          datagram: {_first: false, _second: true},
        );

        expect(await _udpOf(resolvers: resolvers), UdpCheck.carried);
        expect(
          resolvers.asked,
          unorderedEquals(['$_first tcp', '$_first udp', '$_second udp']),
        );
      },
    );

    test('is dropped only where the same resolver answered over TCP', () async {
      final silent = {_first: false, _second: false};

      expect(
        await _udpOf(resolvers: _Resolvers(stream: true, datagram: silent)),
        UdpCheck.dropped,
      );
      expect(
        await _udpOf(resolvers: _Resolvers(stream: false, datagram: silent)),
        UdpCheck.unanswered,
      );
    });

    test('an engine that cannot ask says nothing', () async {
      expect(
        await _udpOf(
          resolvers: _Resolvers(
            stream: true,
            datagram: {_first: false, _second: null},
          ),
        ),
        UdpCheck.notAsked,
      );
    });

    test('is not used without an XRay session to ask', () async {
      expect(await _udpOf(), UdpCheck.notUsed);
      expect(
        await _udpOf(connected: false, resolvers: _Resolvers(stream: true)),
        UdpCheck.notUsed,
      );
    });
  });
}
