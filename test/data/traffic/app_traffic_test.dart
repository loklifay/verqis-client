import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/traffic/app_traffic.dart';
import 'package:flutter_test/flutter_test.dart';

import '../desktop/fake_service.dart';

final class _CountingChannel extends SystemChannelDefaults {
  bool granted = true;
  UidTrafficReading reading = (networkTypes: const {}, rows: const []);
  final List<DateTime> starts = [];

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> usageAccessGranted() async => granted;

  @override
  Future<UidTrafficReading> uidTraffic({required DateTime start}) async {
    starts.add(start);
    return reading;
  }
}

void main() {
  group('the service counting by program', () {
    late FakeService service;
    late ServiceClient client;

    setUp(() {
      service = FakeService();
      client = ServiceClient(service.connect);
    });

    tearDown(() => client.dispose());

    // Skipped when the client is cloned without the service beside it.
    const fixture = '../verqis-service/internal/rpc/testdata/app_traffic.json';
    final noService = File(fixture).existsSync()
        ? false
        : 'no service beside this repository';

    test('reads the answer the service writes', () async {
      service.appTraffic =
          jsonDecode(File(fixture).readAsStringSync()) as Map<String, Object?>;

      final reading = await ServiceAppTrafficSource(
        client,
        ownExecutable: r'C:\Verqis\verqis.exe',
      ).read();

      expect(reading.since, DateTime.fromMillisecondsSinceEpoch(1756400000000));
      final count = reading.counts.single;
      expect(
        count.owner,
        const ProgramOwner(
          path: r'C:\Program Files\Browser\browser.exe',
          name: 'browser.exe',
        ),
      );
      expect(count.received, 1048576);
      expect(count.sent, 65536);
      expect(reading.sampledAt, const Duration(milliseconds: 81250));
      expect(
        count.owner,
        isA<ProgramOwner>().having(
          (owner) => owner.sandboxed,
          'sandboxed',
          true,
        ),
      );
    }, skip: noService);

    test('leaves out this window whatever the case of its path', () async {
      service.appTraffic = <String, Object?>{
        'sinceMillis': 1,
        'programs': <Object?>[
          <String, Object?>{
            'path': r'c:\verqis\VERQIS.EXE',
            'name': 'VERQIS.EXE',
            'received': 10,
            'sent': 10,
          },
          <String, Object?>{
            'path': r'C:\Apps\chat.exe',
            'name': 'chat.exe',
            'received': 5,
            'sent': 1,
          },
        ],
      };

      final reading = await ServiceAppTrafficSource(
        client,
        ownExecutable: r'C:\Verqis\verqis.exe',
      ).read();

      expect(reading.counts.map((count) => count.owner), [
        const ProgramOwner(path: r'C:\Apps\chat.exe', name: 'chat.exe'),
      ]);
    });

    test('a trace that would not start is a failed call', () async {
      service.nextError = const ServiceError(
        ServiceErrorCode.appTraffic,
        'app_traffic',
      );

      await expectLater(
        ServiceAppTrafficSource(client).read(),
        throwsA(const PlatformFailure(PlatformFailureReason.callFailed)),
      );
    });
  });

  group('the system counting by uid', () {
    late _CountingChannel channel;
    late DateTime now;
    late AndroidAppTrafficSource source;

    setUp(() {
      channel = _CountingChannel();
      now = DateTime(2026, 10, 23, 12);
      source = AndroidAppTrafficSource(channel, now: () => now);
    });

    test(
      'counts from local midnight, so the first reading has numbers',
      () async {
        channel.reading = (
          networkTypes: const {0, 1},
          rows: const [
            (uid: 10100, received: 5000, sent: 700),
            (uid: 10200, received: 0, sent: 0),
          ],
        );

        final reading = await source.read();

        expect(channel.starts.single, DateTime(2026, 10, 23));
        expect(reading.since, DateTime(2026, 10, 23));
        expect(reading.networkTypes, {0, 1});
        expect(
          {
            for (final count in reading.counts)
              count.owner: (count.received, count.sent),
          },
          {const UidOwner(10100): (5000, 700)},
        );
      },
    );

    test('a new day counts over from its own midnight', () async {
      final today = await source.read();
      now = DateTime(2026, 10, 24, 0, 5);

      final tomorrow = await source.read();

      expect(tomorrow.since, isNot(today.since));
      expect(channel.starts.last, DateTime(2026, 10, 24));
    });

    test('usage access not given stands in the way', () async {
      channel.granted = false;

      expect(await source.needsAccess(), isTrue);
    });
  });

  group('a program', () {
    test('two Linux paths apart in case are two programs', () {
      expect(
        const ProgramOwner(path: '/opt/tool/run', name: 'run'),
        isNot(const ProgramOwner(path: '/opt/Tool/run', name: 'run')),
      );
    });
  });
}
