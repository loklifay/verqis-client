// Asks a real server which services let it in, with the command the screen
// sends. Read-only, credentials come from the environment or `../.env`.
//
//   flutter test test_live/service_availability_live_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/traffic/service_availability.dart';

import 'live_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'every service answers the server with a verdict, from either route',
    () async {
      final session = await DartSshSession.connect(
        hostName: liveSetting('VPS_HOST'),
        credentials: vpsCredentials(defaultUser: 'root'),
        checkHostKey: const AnyHostKey(),
      );
      try {
        final route = await session.run(
          r'ip -4 route get 1.1.1.1 | sed -n "s/.* src \([0-9.]*\).*/\1/p"',
        );
        final source = route.stdout.trim();
        expect(InternetAddress.tryParse(source), isNotNull);

        final result = await session.run(serviceCheckCommand([source]));
        final check = readServiceCheck(result.stdout, pinned: [source]);
        if (check is! ServicesAnswered) fail('the server has no curl');

        final [machine, pinned] = check.exits;
        for (final (index, answer) in machine.answers.indexed) {
          stdout.writeln(
            '${answer.service.name}: ${answer.reach.name} '
            '${answer.region ?? ''} / ${pinned.answers[index].reach.name}',
          );
        }
        expect(
          machine.answers.map((answer) => answer.reach),
          isNot(contains(ServiceReach.unanswered)),
        );
        expect(
          pinned.answers.map((answer) => answer.reach),
          machine.answers.map((answer) => answer.reach),
        );
      } finally {
        await session.close();
      }
    },
    skip: liveSetting('VPS_HOST').isEmpty ? 'VPS_HOST is not set' : false,
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
