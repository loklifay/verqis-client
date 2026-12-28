import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/image_architecture.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

/// Published on Docker Hub for x86-64 alone. A new base image
/// fails the coverage test below until it is put here or among the others.
const Set<String> _x86Only = <String>{
  'docker.io/amneziavpn/amneziawg-go',
  'docker.io/amneziavpn/amnezia-wg',
  'docker.io/amneziavpn/mtproxy',
  'docker.io/amneziavpn/tproxy',
  'docker.io/amneziavpn/torpress',
  'docker.io/atmoz/sftp',
  'docker.io/3proxy/3proxy',
};

const Set<String> _everyMachine = <String>{
  'docker.io/library/alpine',
  'docker.io/library/debian',
  'docker.io/library/golang',
};

Map<String, List<String>> _baseImagesByFolder() => {
  for (final folder in Directory('assets/server_scripts').listSync())
    if (File('${folder.path}/Dockerfile').existsSync())
      folder.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty): [
        for (final line in File('${folder.path}/Dockerfile').readAsLinesSync())
          if (line.startsWith('FROM '))
            line.substring('FROM '.length).split(RegExp(r'[\s:]')).first,
      ],
};

void main() {
  group('the table of machines', () {
    test('names every container that has a Dockerfile', () {
      expect(imageMachines.keys.toSet(), _baseImagesByFolder().keys.toSet());
    });

    test('every base image has been looked up', () {
      for (final images in _baseImagesByFolder().values) {
        for (final image in images) {
          expect(
            _x86Only.contains(image) || _everyMachine.contains(image),
            isTrue,
            reason: '$image is in neither list',
          );
        }
      }
    });

    test('every base image names its registry', () {
      for (final images in _baseImagesByFolder().values) {
        for (final image in images) {
          expect(image.split('/').first, contains('.'), reason: image);
        }
      }
    });

    test('an image made for x86-64 alone keeps its folder there', () {
      _baseImagesByFolder().forEach((folder, images) {
        if (images.any(_x86Only.contains) &&
            !sourceBuiltFolders.contains(folder)) {
          expect(imageMachines[folder], {'x86_64'}, reason: folder);
        }
      });
    });

    test(
      'an image made for every machine does not hold its folder to x86-64',
      () {
        _baseImagesByFolder().forEach((folder, images) {
          if (images.every(_everyMachine.contains)) {
            expect(imageMachines[folder], contains('aarch64'), reason: folder);
          }
        });
      },
    );
  });

  group('the server\'s processor', () {
    test('an ARM server is refused before an image that cannot run there', () {
      final session = FakeSshSession()..answer('uname -m', stdout: 'aarch64\n');

      expect(
        checkImageMachine(session, 'awg_legacy'),
        throwsA(const ServerFailure(ServerFailureReason.imageArchitecture)),
      );
    });

    test('an ARM server goes on to an image made for it', () async {
      final session = FakeSshSession()..answer('uname -m', stdout: 'arm64\n');

      expect(await checkImageMachine(session, 'xray'), 'aarch64');
    });

    test('only AmneziaWG is compiled on the server', () {
      expect(compilesOnServer('awg'), isTrue);
      expect(compilesOnServer('awg_legacy'), isFalse);
      expect(compilesOnServer('xray'), isFalse);
    });

    test('an answer that names nothing is left to the build', () async {
      await checkImageMachine(FakeSshSession(), 'awg_legacy');
      await checkImageMachine(
        FakeSshSession()..answer('uname -m', stdout: 'riscv64\n'),
        'awg_legacy',
      );
    });
  });
}
