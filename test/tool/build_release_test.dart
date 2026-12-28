import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/build_release.dart';
import '../../tool/check.dart' show steps;
import '../../tool/release_layout.dart';
import '../../tool/sign_update_manifest.dart';
import '../../tool/windows_arch.dart';

void main() {
  group('what a release of some halves replaces', () {
    test('Linux alone leaves the Android and Windows halves in place', () {
      final linux = laidOutBy(android: false, windows: false, linux: true);

      expect(linux, ['linux', 'symbols/linux-x64', 'symbols/linux-arm64']);
      expect(
        linux.toSet().intersection(
          laidOutBy(android: true, windows: true, linux: false).toSet(),
        ),
        isEmpty,
      );
    });

    test('every half names its own symbols', () {
      final everything = laidOutBy(android: true, windows: true, linux: true);

      expect(everything.where((part) => part.startsWith('symbols/')), [
        'symbols/apk',
        'symbols/aab',
        'symbols/windows',
        'symbols/linux-x64',
        'symbols/linux-arm64',
      ]);
    });
  });

  group('a release already laid out', () {
    late Directory output;

    setUp(() => output = Directory.systemTemp.createTempSync('build_release'));

    tearDown(() => output.deleteSync(recursive: true));

    void holds(String path) =>
        File('${output.path}/$path').createSync(recursive: true);

    String? complaint({
      List<WindowsArch> architectures = WindowsArch.values,
      bool windows = false,
      bool linux = false,
      bool signing = false,
    }) => replacementComplaint(
      output,
      architectures: architectures,
      windows: windows,
      linux: linux,
      signing: signing,
    );

    test('is not laid over for one architecture while it holds both', () {
      for (final arch in WindowsArch.values) {
        holds('service/${arch.name}/verqis-service.exe');
        holds('symbols/linux-${arch.name}/app.symbols');
      }

      for (final (built, other) in [
        (WindowsArch.x64, WindowsArch.arm64),
        (WindowsArch.arm64, WindowsArch.x64),
      ]) {
        expect(
          complaint(architectures: [built], windows: true),
          contains('service/${other.name}, which'),
        );
        expect(
          complaint(architectures: [built], linux: true),
          contains('symbols/linux-${other.name}, which'),
        );
      }
      expect(complaint(windows: true, linux: true), isNull);
    });

    test('keeps nothing from a run of the same or another half', () {
      holds('service/x64/verqis-service.exe');

      expect(
        complaint(architectures: [WindowsArch.x64], windows: true),
        isNull,
      );
      expect(
        complaint(architectures: [WindowsArch.arm64], linux: true),
        isNull,
      );
    });

    test('is not laid over unsigned once it carries a signed manifest', () {
      expect(complaint(), isNull);
      holds('verqis-update.json.sig');

      expect(complaint(), contains('verqis-update.json'));
      expect(complaint(signing: true), isNull);
    });
  });

  group('a part laid into a signed release', () {
    const version = '2026.12.12+1';
    const repository = 'owner/verqis';
    final seed = List<int>.filled(32, 7);
    late Directory output;

    setUp(() => output = Directory.systemTemp.createTempSync('build_release'));

    tearDown(() => output.deleteSync(recursive: true));

    File apk(String abi) =>
        File('${output.path}/android/verqis-$version-$abi.apk');

    Future<void> lay(String content, {required bool withKey}) {
      final signed = signedManifest(output).isNotEmpty;
      final layout = ReleaseLayout(output, ['android'])..begin();
      return layout.lay(
        ['android'],
        () async {
          dropManifest(output);
          for (final abi in apkNames.values) {
            apk(abi)
              ..createSync(recursive: true)
              ..writeAsStringSync('$content $abi');
          }
        },
        sum: () => describeRelease(
          output,
          signed: signed,
          sign: () async =>
              withKey &&
              await writeUpdateManifest(
                output,
                version,
                repository,
                seed: base64.encode(seed),
                retracted: const [],
              ),
        ),
      );
    }

    Future<List<String>> complaints() async {
      final pair = await Ed25519().newKeyPairFromSeed(seed);
      return updateComplaints(
        output,
        version,
        repository,
        publicKeys: [(await pair.extractPublicKey()).bytes],
      );
    }

    bool pending() => File('${output.path}/$pendingFile').existsSync();

    test('is described by a manifest of its own', () async {
      await lay('first', withKey: true);
      await lay('second', withKey: true);

      expect(
        (await complaints()).where((one) => one.startsWith('android')),
        isEmpty,
      );
      final sums = File('${output.path}/SHA256SUMS').readAsStringSync();
      expect(sums, contains('verqis-update.json.sig'));
      expect(pending(), isFalse);
    });

    test('is never left beside the manifest of the files before it', () async {
      await lay('first', withKey: true);

      await expectLater(
        lay('second', withKey: false),
        throwsA(
          isA<Exception>().having(
            (error) => '$error',
            'message',
            contains('no key to sign it again'),
          ),
        ),
      );

      expect(signedManifest(output), isEmpty);
      expect(pending(), isTrue);
    });

    test('stays unsigned when the release was', () async {
      await lay('first', withKey: false);
      await lay('second', withKey: false);

      expect(signedManifest(output), isEmpty);
      expect(pending(), isFalse);
    });
  });

  test('the sums cover every file but the symbols and the marks', () async {
    final output = Directory.systemTemp.createTempSync('build_release');
    addTearDown(() => output.deleteSync(recursive: true));
    for (final path in [
      'android/verqis.apk',
      'SOURCES.json',
      'SHA256SUMS',
      'PENDING',
      'SHA256SUMS.tmp',
      'symbols/apk/app.symbols',
    ]) {
      File('${output.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync('abc');
    }

    await writeChecksums(output);

    const abc =
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
    expect(
      File('${output.path}/SHA256SUMS').readAsStringSync(),
      '$abc  SOURCES.json\n$abc  android/verqis.apk\n',
    );
  });

  group('the gate beside the builds', () {
    test('leaves each compile check to the build that repeats it', () {
      expect(
        gateArguments(android: true, windows: true, host: Abi.windowsX64),
        ['run', 'tool/check.dart', '--skip', 'aot app,aot windows,aot console'],
      );
      expect(
        gateArguments(android: false, windows: false, host: Abi.windowsX64),
        ['run', 'tool/check.dart'],
      );
    });

    test('keeps the x64 check on a host that builds another', () {
      expect(
        gateArguments(android: false, windows: true, host: Abi.windowsArm64),
        ['run', 'tool/check.dart', '--skip', 'aot console'],
      );
    });

    test('skips only steps the gate has', () {
      final names = steps.map((step) => step.name).toSet();
      final skipped = gateArguments(
        android: true,
        windows: true,
        host: Abi.windowsX64,
      ).last.split(',');

      expect(skipped, everyElement(isIn(names)));
    });
  });

  group('the container of a Linux build', () {
    test('packages are built from the sources, the service and the cache', () {
      expect(
        linuxRunArguments(
          platform: 'linux/arm64',
          container: 'verqis-linux-arm64-1',
          source: '/checkout',
          service: '/service',
          output: '/checkout/build/linux-packages/arm64',
          pubCache: 'verqis-pub-cache-arm64',
          options: [
            '-v',
            '/natives:/natives:ro',
            '-e',
            'VERQIS_NATIVES=/natives',
          ],
          image: 'verqis-linux-build:arm64',
          command: ['bash', '/src/tool/linux/package.sh'],
        ),
        [
          'run',
          '--rm',
          '--platform',
          'linux/arm64',
          '--name',
          'verqis-linux-arm64-1',
          '-v',
          '/checkout:/src:ro',
          '-v',
          '/service:/service:ro',
          '-v',
          '/checkout/build/linux-packages/arm64:/out',
          '-v',
          'verqis-pub-cache-arm64:/opt/pub-cache',
          '-v',
          'verqis-go-cache:/opt/go-path',
          '-e',
          'GOCACHE=/opt/go-path/cache',
          '-v',
          '/natives:/natives:ro',
          '-e',
          'VERQIS_NATIVES=/natives',
          'verqis-linux-build:arm64',
          'bash',
          '/src/tool/linux/package.sh',
        ],
      );
    });

    test('the natives are built in the x64 image on a cache of their own', () {
      expect(
        linuxRunArguments(
          platform: 'linux/amd64',
          container: 'verqis-linux-natives-arm64-1',
          source: '/checkout',
          service: '/service',
          output: '/checkout/build/linux-packages/natives-arm64',
          pubCache: crossPubCache,
          image: 'verqis-linux-build:x64',
          command: ['bash', '/src/tool/linux/cross.sh', 'arm64'],
        ),
        [
          'run',
          '--rm',
          '--platform',
          'linux/amd64',
          '--name',
          'verqis-linux-natives-arm64-1',
          '-v',
          '/checkout:/src:ro',
          '-v',
          '/service:/service:ro',
          '-v',
          '/checkout/build/linux-packages/natives-arm64:/out',
          '-v',
          'verqis-pub-cache-cross:/opt/pub-cache',
          '-v',
          'verqis-go-cache:/opt/go-path',
          '-e',
          'GOCACHE=/opt/go-path/cache',
          'verqis-linux-build:x64',
          'bash',
          '/src/tool/linux/cross.sh',
          'arm64',
        ],
      );
    });
  });
}
