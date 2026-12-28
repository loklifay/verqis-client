import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/update/update_installer.dart';
import 'package:verqis_client/domain/update/release_version.dart';
import 'package:verqis_client/domain/update/update_release.dart';

import '../desktop/fake_service.dart';
import '../until.dart';

const Duration _tick = Duration(milliseconds: 20);

UpdateRelease _release({String platform = 'windows-x64'}) => UpdateRelease(
  version: const ReleaseVersion(2026, 10, 11, 1),
  signed: DateTime.utc(2026, 11, 7),
  assets: <String, UpdateAsset>{
    platform: UpdateAsset(
      name: 'VerqisSetup-x64.exe',
      url: Uri.parse('https://example.com/VerqisSetup-x64.exe'),
      sha256: '00',
      size: 1,
    ),
  },
  manifest: '{"version":"2026.10.11+1"}',
  signature: 'c2lnbmVk',
);

void main() {
  late FakeService service;
  late ServiceClient client;
  late WindowsUpdateInstaller installer;

  Future<void> connect(FakeService fake) async {
    service = fake;
    client = ServiceClient(service.connect, _tick);
    installer = WindowsUpdateInstaller(client);
    await until('a ready client', () => client.status == ServiceStatus.ready);
  }

  setUp(() => connect(FakeService()));

  tearDown(() => client.dispose());

  group('WindowsUpdateInstaller', () {
    test('offers a release with a Windows build and no other', () {
      expect(installer.offers(_release()), isTrue);
      expect(
        installer.offers(_release(platform: 'android-arm64-v8a')),
        isFalse,
      );
    });

    test('offers only the build the service installs', () async {
      expect(installer.offers(_release(platform: 'windows-arm64')), isFalse);

      await client.dispose();
      await connect(FakeService(platform: 'windows-arm64'));

      expect(installer.offers(_release(platform: 'windows-arm64')), isTrue);
      expect(installer.offers(_release()), isFalse);
    });

    test('cannot tell before the service has answered, and says when it '
        'has', () async {
      await client.dispose();
      service = FakeService()..running = false;
      client = ServiceClient(service.connect, _tick);
      installer = WindowsUpdateInstaller(client);
      final learned = installer.learned.first;

      expect(installer.offers(_release()), isNull);

      service.running = true;
      await learned;
      expect(installer.offers(_release()), isTrue);
    });

    test('a service that installs nothing is offered nothing', () async {
      await client.dispose();
      await connect(FakeService(platform: null));

      expect(installer.offers(_release()), isFalse);
    });

    test('hands the service the signed manifest and nothing else', () async {
      final result = await installer.install(_release(), onProgress: (_, _) {});

      expect(result, isA<Success<void>>());
      final request = service.requests.last;
      expect(request['method'], ServiceProtocol.methodUpdateInstall);
      expect(request['params'], <String, Object?>{
        'manifest': '{"version":"2026.10.11+1"}',
        'signature': 'c2lnbmVk',
      });
    });

    test('a refusal of the service comes back as its reason', () async {
      service.nextError = const ServiceError(
        ServiceErrorCode.update,
        'unsigned',
      );

      final result = await installer.install(_release(), onProgress: (_, _) {});

      expect(
        result,
        isA<Failure<void>>().having(
          (failure) => failure.failure,
          'failure',
          const UpdateFailure(UpdateFailureReason.unsigned),
        ),
      );
    });
  });
}
