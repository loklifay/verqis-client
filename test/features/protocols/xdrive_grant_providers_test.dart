import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/data/net/https_fetch.dart';
import 'package:verqis_client/data/xray/google_drive_auth.dart';
import 'package:verqis_client/features/protocols/xdrive_grant_providers.dart';

/// Google with no wait between polls, answering the token as [tokens] say.
/// [asked] gathers the methods and addresses in the order they were asked.
GoogleDriveAuth _google(
  List<Map<String, Object?>> tokens, {
  List<String>? asked,
}) {
  final queue = [...tokens];
  return GoogleDriveAuth(
    post:
        (
          url, {
          required what,
          required body,
          required contentType,
          headers = const {},
          method = 'POST',
        }) async {
          asked?.add('$method $url');
          if (method == 'DELETE') return (status: 204, body: '');
          final answer = switch ('$url') {
            'https://oauth2.googleapis.com/revoke' => const <String, Object?>{},
            'https://oauth2.googleapis.com/device/code' => {
              'user_code': 'ABCD',
              'verification_url': 'https://www.google.com/device',
              'device_code': 'device',
              'interval': 0,
            },
            'https://www.googleapis.com/drive/v3/files' => {'id': 'folder'},
            _ when body.contains('refresh_token=') => {'access_token': 'ya29'},
            _ => queue.removeAt(0),
          };
          final refused = answer.containsKey('error');
          final HttpsReply reply = (
            status: refused ? 428 : 200,
            body: jsonEncode(answer),
          );
          return reply;
        },
  );
}

ProviderContainer _container(GoogleDriveAuth auth) {
  final container = ProviderContainer(
    overrides: [googleDriveAuthProvider.overrideWithValue(auth)],
  );
  addTearDown(container.dispose);
  container.listen(xdriveGrantControllerProvider, (_, _) {});
  return container;
}

void main() {
  test(
    'a grant arrives with a folder of its own once Google allows it',
    () async {
      final container = _container(
        _google([
          {'error': 'authorization_pending'},
          {'refresh_token': '1//r'},
        ]),
      );

      await container
          .read(xdriveGrantControllerProvider.notifier)
          .start(clientId: 'id', clientSecret: 's');

      final state = container.read(xdriveGrantControllerProvider);
      final grant = switch (state) {
        XdriveGrantDone(grant: final XrayGoogleDriveGrant grant) => grant,
        final other => throw TestFailure('expected a grant, got $other'),
      };
      expect(grant.refreshToken, '1//r');
      expect(grant.folder, 'folder');
    },
  );

  test('a reissue drops the old folder and revokes the old grant before asking '
      'for a code', () async {
    final asked = <String>[];
    final container = _container(
      _google([
        {'refresh_token': '1//new'},
      ], asked: asked),
    );

    await container
        .read(xdriveGrantControllerProvider.notifier)
        .start(
          clientId: 'id',
          clientSecret: 's',
          replacing: const XrayGoogleDriveGrant(
            clientId: 'id',
            clientSecret: 's',
            refreshToken: '1//old',
            folder: 'old',
          ),
        );

    expect(asked.take(4), [
      'POST https://oauth2.googleapis.com/token',
      'DELETE https://www.googleapis.com/drive/v3/files/old',
      'POST https://oauth2.googleapis.com/revoke',
      'POST https://oauth2.googleapis.com/device/code',
    ]);
    expect(
      container.read(xdriveGrantControllerProvider),
      isA<XdriveGrantDone>().having(
        (done) => done.grant,
        'grant',
        isA<XrayGoogleDriveGrant>().having(
          (grant) => grant.refreshToken,
          'refreshToken',
          '1//new',
        ),
      ),
    );
  });

  test('a bucket replacing a Google grant revokes it and asks Google nothing '
      'else', () async {
    final asked = <String>[];
    final container = _container(_google(const [], asked: asked));

    await container
        .read(xdriveGrantControllerProvider.notifier)
        .connectS3(
          endpoint: 'https://storage.example.com',
          region: '',
          bucket: 'exchange',
          pathStyle: true,
          accessKey: 'AKIAIOSFODNN7EXAMPLE',
          secretKey: 'secret',
          replacing: const XrayGoogleDriveGrant(
            clientId: 'id',
            clientSecret: 's',
            refreshToken: '1//old',
            folder: 'old',
          ),
        );

    expect(asked, [
      'POST https://oauth2.googleapis.com/token',
      'DELETE https://www.googleapis.com/drive/v3/files/old',
      'POST https://oauth2.googleapis.com/revoke',
    ]);
    final grant = switch (container.read(xdriveGrantControllerProvider)) {
      XdriveGrantDone(grant: final XrayS3Grant grant) => grant,
      final other => throw TestFailure('expected a bucket, got $other'),
    };
    expect(grant.bucket, 'exchange');
    expect(grant.folder, matches(RegExp(r'^x-[0-9a-z]{8}$')));
  });

  test('a bucket replacing a bucket asks nobody', () async {
    final asked = <String>[];
    final container = _container(_google(const [], asked: asked));

    await container
        .read(xdriveGrantControllerProvider.notifier)
        .connectS3(
          endpoint: 'https://storage.example.com',
          region: 'ru-central1',
          bucket: 'exchange',
          pathStyle: true,
          accessKey: 'new',
          secretKey: 'secret',
          replacing: const XrayS3Grant(
            endpoint: 'https://storage.example.com',
            region: 'ru-central1',
            bucket: 'exchange',
            pathStyle: true,
            accessKey: 'old',
            secretKey: 'old',
            folder: 'x-old',
          ),
        );

    expect(asked, isEmpty);
    expect(
      container.read(xdriveGrantControllerProvider),
      isA<XdriveGrantDone>(),
    );
  });

  test('a refusal ends the wait with its reason', () async {
    final container = _container(
      _google([
        {'error': 'access_denied'},
      ]),
    );

    await container
        .read(xdriveGrantControllerProvider.notifier)
        .start(clientId: 'id', clientSecret: 's');

    expect(
      container.read(xdriveGrantControllerProvider),
      isA<XdriveGrantFailed>().having(
        (failed) => failed.failure,
        'failure',
        const GoogleFailure(GoogleFailureReason.denied),
      ),
    );
  });
}
