import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/net/https_fetch.dart';
import 'package:verqis_client/data/xray/google_drive_auth.dart';

/// Answers each address with the next reply queued for it and remembers bodies.
final class _Google {
  _Google(this.replies);

  final Map<String, List<HttpsReply>> replies;
  final List<
    ({String method, String url, String body, Map<String, String> headers})
  >
  asked = [];

  Future<HttpsReply> post(
    Uri url, {
    required String what,
    required String body,
    required String contentType,
    Map<String, String> headers = const {},
    String method = 'POST',
  }) async {
    asked.add((method: method, url: '$url', body: body, headers: headers));
    final queue = replies['$url'] ?? const [];
    return queue.isEmpty ? (status: null, body: null) : queue.removeAt(0);
  }
}

HttpsReply _answer(int status, Map<String, Object?> body) =>
    (status: status, body: jsonEncode(body));

const String _device = 'https://oauth2.googleapis.com/device/code';
const String _token = 'https://oauth2.googleapis.com/token';
const String _files = 'https://www.googleapis.com/drive/v3/files';
const String _revoke = 'https://oauth2.googleapis.com/revoke';

void main() {
  group('the device flow', () {
    test(
      'asks for the Drive files of this client and reads the code',
      () async {
        final google = _Google({
          _device: [
            _answer(200, {
              'user_code': 'ABCD-EFGH',
              'verification_url': 'https://www.google.com/device',
              'device_code': 'device',
              'interval': 5,
              'expires_in': 1800,
            }),
          ],
        });

        final code = await GoogleDriveAuth(post: google.post).requestCode('id');

        expect(code.userCode, 'ABCD-EFGH');
        expect(
          code.verificationUrl,
          Uri.parse('https://www.google.com/device'),
        );
        expect(code.interval, const Duration(seconds: 5));
        expect(
          Uri.splitQueryString(google.asked.single.body)['scope'],
          googleDriveScope,
        );
      },
    );

    test(
      'waits while nobody answered and keeps the token once allowed',
      () async {
        final google = _Google({
          _token: [
            _answer(428, {'error': 'authorization_pending'}),
            _answer(200, {'access_token': 'a', 'refresh_token': '1//r'}),
          ],
        });
        final auth = GoogleDriveAuth(post: google.post);

        Future<({String? refreshToken, GoogleGrantRefusal? refusal})> poll() =>
            auth.poll(clientId: 'id', clientSecret: 's', deviceCode: 'device');

        expect((await poll()).refusal, GoogleGrantRefusal.pending);
        expect((await poll()).refreshToken, '1//r');
      },
    );

    test('says a client of the wrong kind apart from the network', () async {
      final refused = GoogleDriveAuth(
        post: _Google({
          _device: [
            _answer(401, {'error': 'invalid_client'}),
          ],
        }).post,
      );
      final silent = GoogleDriveAuth(post: _Google({}).post);

      await expectLater(
        refused.requestCode('id'),
        throwsA(const GoogleFailure(GoogleFailureReason.clientRefused)),
      );
      await expectLater(
        silent.requestCode('id'),
        throwsA(const GoogleFailure(GoogleFailureReason.unreachable)),
      );
    });
  });

  test(
    'a revoke takes a token already dead as done, not the network',
    () async {
      final google = _Google({
        _revoke: [
          _answer(200, const {}),
          _answer(400, {'error': 'invalid_token'}),
        ],
      });
      final auth = GoogleDriveAuth(post: google.post);

      await auth.revoke('1//old');
      await auth.revoke('1//old');

      expect(Uri.splitQueryString(google.asked.first.body)['token'], '1//old');
      await expectLater(
        auth.revoke('1//old'),
        throwsA(const GoogleFailure(GoogleFailureReason.unreachable)),
      );
    },
  );

  test(
    'the old folder goes with an access token, and one gone is done',
    () async {
      final google = _Google({
        _token: [
          _answer(200, {'access_token': 'ya29.access'}),
          _answer(200, {'access_token': 'ya29.access'}),
        ],
        '$_files/old-folder': [(status: 204, body: ''), _answer(404, const {})],
      });
      final auth = GoogleDriveAuth(post: google.post);

      Future<void> delete() => auth.deleteFolder(
        clientId: 'id',
        clientSecret: 's',
        refreshToken: '1//r',
        folder: 'old-folder',
      );
      await delete();
      await delete();

      expect(google.asked[1].method, 'DELETE');
      expect(google.asked[1].headers['authorization'], 'Bearer ya29.access');
    },
  );

  test('the folder is made with an access token the grant buys', () async {
    final google = _Google({
      _token: [
        _answer(200, {'access_token': 'ya29.access'}),
      ],
      _files: [
        _answer(200, {'id': 'folder-id'}),
      ],
    });

    final folder = await GoogleDriveAuth(post: google.post).createFolder(
      clientId: 'id',
      clientSecret: 's',
      refreshToken: '1//r',
      name: 'x-folder',
    );

    expect(folder, 'folder-id');
    expect(google.asked.last.headers['authorization'], 'Bearer ya29.access');
    expect(
      jsonDecode(google.asked.last.body),
      containsPair('mimeType', 'application/vnd.google-apps.folder'),
    );
  });
}
