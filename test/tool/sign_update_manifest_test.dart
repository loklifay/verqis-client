import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/update/update_manifest.dart';
import 'package:verqis_client/domain/update/release_version.dart';
import 'package:verqis_client/domain/update/retraction.dart';

import '../../tool/sign_update_manifest.dart';

void main() {
  test('the manifest names what was laid out and the key signs it', () async {
    final release = Directory.systemTemp.createTempSync('release');
    addTearDown(() => release.deleteSync(recursive: true));
    Directory('${release.path}/android').createSync();
    File('${release.path}/android/verqis-2026.9.28+1-arm64-v8a.apk')
        .writeAsStringSync('apk');

    final seed = List<int>.filled(32, 7);
    final written = await writeUpdateManifest(
      release,
      '2026.9.28+1',
      'owner/verqis-client',
      seed: base64.encode(seed),
      now: DateTime.utc(2026, 11, 7, 12, 30, 15, 999),
    );
    final publicKey = await (await Ed25519().newKeyPairFromSeed(seed))
        .extractPublicKey();
    final read = await verifiedRelease(
      manifest: File('${release.path}/verqis-update.json').readAsStringSync(),
      signature: File('${release.path}/verqis-update.json.sig')
          .readAsStringSync(),
      publicKeys: [publicKey.bytes],
    );

    expect(written, isTrue);
    expect(read?.version.toString(), '2026.9.28+1');
    expect(read?.signed, DateTime.utc(2026, 11, 7, 12, 30, 15));
    expect(read?.assets.keys, ['android-arm64-v8a']);
    expect(
      read?.assets['android-arm64-v8a']?.url.toString(),
      'https://github.com/owner/verqis-client/releases/download/'
      'v2026.9.28/verqis-android-arm64.apk',
    );
  });

  test('the withdrawals travel signed with every manifest', () async {
    final release = Directory.systemTemp.createTempSync('release');
    addTearDown(() => release.deleteSync(recursive: true));
    final seed = List<int>.filled(32, 7);

    await writeUpdateManifest(
      release,
      '2026.12.5',
      'owner/verqis-client',
      seed: base64.encode(seed),
      retracted: [
        {'version': '2026.12.3', 'reason': 'security'},
      ],
    );
    final publicKey = await (await Ed25519().newKeyPairFromSeed(seed))
        .extractPublicKey();
    final read = await verifiedRelease(
      manifest: File('${release.path}/verqis-update.json').readAsStringSync(),
      signature: File('${release.path}/verqis-update.json.sig')
          .readAsStringSync(),
      publicKeys: [publicKey.bytes],
    );

    expect(read?.retracted, {
      const ReleaseVersion(2026, 12, 3, 0): RetractionReason.security,
    });
  });

  test('a withdrawal an installed copy would misread is refused', () async {
    final release = Directory.systemTemp.createTempSync('release');
    addTearDown(() => release.deleteSync(recursive: true));
    Future<bool> withdrawing(Map<String, Object?> entry) => writeUpdateManifest(
      release,
      '2026.12.5',
      'owner/verqis-client',
      seed: base64.encode(List<int>.filled(32, 7)),
      retracted: [entry],
    );

    for (final entry in [
      {'version': '2026.12.5', 'reason': 'security'},
      {'version': '2026.12.7', 'reason': 'security'},
      {'version': 'last week', 'reason': 'security'},
      {'version': '2026.12.3', 'reason': 'because'},
    ]) {
      await expectLater(withdrawing(entry), throwsFormatException);
    }
  });

  test('the list in the repository is one the tool accepts', () async {
    final listed = jsonDecode(File(retractedReleasesPath).readAsStringSync());

    expect(listed, isA<List<Object?>>());
  });

  group('a complete release', () {
    const version = '2026.12.5+1';
    const repository = 'owner/verqis-client';
    const paths = <String>[
      'android/verqis-$version-arm64-v8a.apk',
      'android/verqis-$version-armeabi-v7a.apk',
      'windows/VerqisSetup-$version-x64.exe',
      'windows/VerqisSetup-$version-arm64.exe',
    ];
    late Directory release;

    setUp(() {
      release = Directory.systemTemp.createTempSync('release');
      for (final path in paths) {
        File('${release.path}/$path')
          ..createSync(recursive: true)
          ..writeAsStringSync(path);
      }
    });

    tearDown(() => release.deleteSync(recursive: true));

    Future<void> sign() => writeUpdateManifest(
      release,
      version,
      repository,
      seed: base64.encode(List<int>.filled(32, 7)),
      retracted: const [],
    );

    Future<List<String>> complaints({
      String of = version,
      String from = repository,
      int key = 7,
    }) async {
      final pair = await Ed25519().newKeyPairFromSeed(
        List<int>.filled(32, key),
      );
      return updateComplaints(
        release,
        of,
        from,
        publicKeys: [(await pair.extractPublicKey()).bytes],
      );
    }

    test('updates every platform', () async {
      await sign();

      expect(await complaints(), isEmpty);
    });

    test('signed by a key the application does not know is refused', () async {
      await sign();

      expect(await complaints(key: 8), [contains('no key')]);
      expect(await updateComplaints(release, version, repository), [
        contains('no key'),
      ]);
    });

    test('names the platform whose file is missing', () async {
      File('${release.path}/${paths.last}').deleteSync();
      await sign();

      expect(await complaints(), [startsWith('windows-arm64: no ')]);
    });

    test('names the platform whose file is empty', () async {
      File('${release.path}/${paths.first}').writeAsStringSync('');
      await sign();

      expect(await complaints(), [startsWith('android-arm64-v8a: no usable')]);
    });

    test('names the file changed after it was signed', () async {
      await sign();
      File('${release.path}/${paths[2]}').writeAsStringSync('rebuilt');

      expect(await complaints(), [startsWith('windows-x64: ')]);
    });

    test('of another version or repository is refused', () async {
      await sign();

      expect(
        await complaints(of: '2026.12.6'),
        contains(contains('not of 2026.12.6')),
      );
      expect(await complaints(from: 'someone/else'), hasLength(paths.length));
    });

    test('without a manifest is refused', () async {
      expect(await complaints(), [contains('missing')]);
    });
  });
}
