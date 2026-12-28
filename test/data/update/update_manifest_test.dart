import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/update/update_manifest.dart';
import 'package:verqis_client/domain/update/release_version.dart';
import 'package:verqis_client/domain/update/retraction.dart';

/// Signed with a test key and checked by the service too: both sign the same bytes.
const String _fixture = 'test/data/update/signed_release.json';

Map<String, Object?> _signed() =>
    jsonDecode(File(_fixture).readAsStringSync()) as Map<String, Object?>;

List<int> _key() => base64.decode(_signed()['publicKey']! as String);

void main() {
  test('a manifest the release key signed is read', () async {
    final signed = _signed();
    final release = await verifiedRelease(
      manifest: signed['manifest']! as String,
      signature: signed['signature']! as String,
      publicKeys: [List<int>.filled(32, 1), _key()],
    );

    expect(release?.version, const ReleaseVersion(2026, 9, 28, 1));
    expect(release?.signed, DateTime.utc(2026, 11, 7));
    expect(release?.assets['windows-x64']?.size, 30000000);
    expect(release?.assets['android-arm64-v8a']?.url.scheme, 'https');
  });

  test('an edited manifest or another key is no release at all', () async {
    final signed = _signed();
    final manifest = signed['manifest']! as String;
    final signature = signed['signature']! as String;

    expect(
      await verifiedRelease(
        manifest: manifest.replaceFirst('30000000', '30000001'),
        signature: signature,
        publicKeys: [_key()],
      ),
      isNull,
    );
    expect(
      await verifiedRelease(
        manifest: manifest,
        signature: signature,
        publicKeys: [List<int>.filled(32, 1)],
      ),
      isNull,
    );
    expect(
      await verifiedRelease(
        manifest: manifest,
        signature: signature,
        publicKeys: const [],
      ),
      isNull,
    );
  });

  test(
    'a withdrawal reads its version, and an unknown word as other',
    () async {
      final seed = List<int>.filled(32, 3);
      final keyPair = await Ed25519().newKeyPairFromSeed(seed);
      final manifest = jsonEncode({
        'version': '2026.12.5',
        'signed': '2026-12-12T00:00:00.000Z',
        'assets': <String, Object?>{},
        'retracted': [
          {'version': '2026.12.3', 'reason': 'data'},
          {'version': '2026.12.4+2', 'reason': 'a word from later'},
          {'version': 'not one', 'reason': 'security'},
        ],
      });
      final signature = await Ed25519().sign(
        utf8.encode(manifest),
        keyPair: keyPair,
      );

      final release = await verifiedRelease(
        manifest: manifest,
        signature: base64.encode(signature.bytes),
        publicKeys: [(await keyPair.extractPublicKey()).bytes],
      );

      expect(release?.retracted, {
        const ReleaseVersion(2026, 12, 3, 0): RetractionReason.data,
        const ReleaseVersion(2026, 12, 4, 2): RetractionReason.other,
      });
    },
  );

  test('a manifest from before withdrawals has none', () async {
    final signed = _signed();
    final release = await verifiedRelease(
      manifest: signed['manifest']! as String,
      signature: signed['signature']! as String,
      publicKeys: [_key()],
    );

    expect(release?.retracted, isEmpty);
  });

  group('the order of releases', () {
    test('the build tells two releases of one day apart', () {
      final installed = ReleaseVersion.parse('2026.9.27+1')!;
      expect(ReleaseVersion.parse('2026.9.27+2')!.isNewerThan(installed), true);
      expect(ReleaseVersion.parse('2026.9.28')!.isNewerThan(installed), true);
      expect(
        ReleaseVersion.parse('2026.9.27+1')!.isNewerThan(installed),
        false,
      );
      expect(
        ReleaseVersion.parse('2026.9.26+9')!.isNewerThan(installed),
        false,
      );
    });

    test('what is not a release is not read as one', () {
      expect(ReleaseVersion.parse('2026.9'), isNull);
      expect(ReleaseVersion.parse('v2026.9.27'), isNull);
      expect(ReleaseVersion.parse(''), isNull);
    });
  });
}
