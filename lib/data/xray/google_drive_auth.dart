import 'dart:convert';

import '../../core/errors.dart';
import '../config/json_read.dart';
import '../net/https_fetch.dart';

/// The only Drive scope the device flow allows besides app data: the files
/// this client made, which is all XDRIVE writes.
const String googleDriveScope = 'https://www.googleapis.com/auth/drive.file';

typedef HttpsPost = Future<HttpsReply> Function(
  Uri url, {
  required String what,
  required String body,
  required String contentType,
  Map<String, String> headers,
  String method,
});

/// What the person types at [verificationUrl]. [deviceCode] is what this side
/// asks the token for.
typedef GoogleDeviceCode = ({
  String userCode,
  Uri verificationUrl,
  String deviceCode,
  Duration interval,
  Duration expiresIn,
});

/// Pending while the person has not answered yet, the rest end the wait.
enum GoogleGrantRefusal { pending, slowDown, denied, expired }

/// Google's OAuth device flow against the owner's own client of the «TVs and
/// Limited Input devices» type, and the Drive folder XDRIVE exchanges in.
final class GoogleDriveAuth {
  const GoogleDriveAuth({this.post = postHttps});

  final HttpsPost post;

  static final Uri _deviceCode = Uri.parse(
    'https://oauth2.googleapis.com/device/code',
  );
  static final Uri _token = Uri.parse('https://oauth2.googleapis.com/token');
  static final Uri _revoke = Uri.parse('https://oauth2.googleapis.com/revoke');
  static final Uri _files = Uri.parse(
    'https://www.googleapis.com/drive/v3/files',
  );
  static const String _form = 'application/x-www-form-urlencoded';

  Future<GoogleDeviceCode> requestCode(String clientId) async {
    final reply = await post(
      _deviceCode,
      what: 'the Google device code',
      body: _encode({'client_id': clientId, 'scope': googleDriveScope}),
      contentType: _form,
    );
    final answer = _json(reply);
    final userCode = readString(answer, 'user_code');
    final deviceCode = readString(answer, 'device_code');
    final url = Uri.tryParse(readString(answer, 'verification_url') ?? '');
    if (reply.status != 200 ||
        userCode == null ||
        deviceCode == null ||
        url == null) {
      throw _refusal(reply, answer);
    }
    return (
      userCode: userCode,
      verificationUrl: url,
      deviceCode: deviceCode,
      interval: Duration(seconds: readInt(answer, 'interval') ?? 5),
      expiresIn: Duration(seconds: readInt(answer, 'expires_in') ?? 1800),
    );
  }

  /// The refresh token once the person has allowed it, or why not yet.
  Future<({String? refreshToken, GoogleGrantRefusal? refusal})> poll({
    required String clientId,
    required String clientSecret,
    required String deviceCode,
  }) async {
    final reply = await post(
      _token,
      what: 'the Google token',
      body: _encode({
        'client_id': clientId,
        'client_secret': clientSecret,
        'device_code': deviceCode,
        'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
      }),
      contentType: _form,
    );
    final answer = _json(reply);
    if (reply.status == 200) {
      final refreshToken = readString(answer, 'refresh_token');
      if (refreshToken == null) throw _refusal(reply, answer);
      return (refreshToken: refreshToken, refusal: null);
    }
    final refusal = switch (readString(answer, 'error')) {
      'authorization_pending' => GoogleGrantRefusal.pending,
      'slow_down' => GoogleGrantRefusal.slowDown,
      'access_denied' => GoogleGrantRefusal.denied,
      'expired_token' => GoogleGrantRefusal.expired,
      _ => throw _refusal(reply, answer),
    };
    return (refreshToken: null, refusal: refusal);
  }

  /// A folder of its own, since `drive.file` sees nothing this client did not
  /// make. Its id is what both ends of XDRIVE poll.
  Future<String> createFolder({
    required String clientId,
    required String clientSecret,
    required String refreshToken,
    required String name,
  }) async {
    final access = await _accessToken(clientId, clientSecret, refreshToken);
    final made = await post(
      _files,
      what: 'the XDRIVE folder',
      body: jsonEncode({
        'name': name,
        'mimeType': 'application/vnd.google-apps.folder',
      }),
      contentType: 'application/json',
      headers: {'authorization': 'Bearer $access'},
    );
    final id = readString(_json(made), 'id');
    if (made.status != 200 || id == null) throw _refusal(made, _json(made));
    return id;
  }

  /// Deletes the folder with what both ends left in it, past the bin. One
  /// already gone is done.
  Future<void> deleteFolder({
    required String clientId,
    required String clientSecret,
    required String refreshToken,
    required String folder,
  }) async {
    final access = await _accessToken(clientId, clientSecret, refreshToken);
    final deleted = await post(
      _files.replace(path: '${_files.path}/${Uri.encodeComponent(folder)}'),
      what: 'the old XDRIVE folder',
      body: '',
      contentType: 'application/json',
      headers: {'authorization': 'Bearer $access'},
      method: 'DELETE',
    );
    if (deleted.status == 204 || deleted.status == 404) return;
    throw _refusal(deleted, _json(deleted));
  }

  Future<String> _accessToken(
    String clientId,
    String clientSecret,
    String refreshToken,
  ) async {
    final token = await post(
      _token,
      what: 'a Google access token',
      body: _encode({
        'client_id': clientId,
        'client_secret': clientSecret,
        'refresh_token': refreshToken,
        'grant_type': 'refresh_token',
      }),
      contentType: _form,
    );
    final access = readString(_json(token), 'access_token');
    if (token.status != 200 || access == null) {
      throw _refusal(token, _json(token));
    }
    return access;
  }

  /// Ends every grant of the owner's project, not this token alone, so it
  /// goes before a new grant. A token already dead is done.
  Future<void> revoke(String refreshToken) async {
    final reply = await post(
      _revoke,
      what: 'the old Google grant',
      body: _encode({'token': refreshToken}),
      contentType: _form,
    );
    final answer = _json(reply);
    if (reply.status == 200 ||
        (reply.status == 400 &&
            readString(answer, 'error') == 'invalid_token')) {
      return;
    }
    throw _refusal(reply, answer);
  }

  static String _encode(Map<String, String> form) => form.entries
      .map(
        (entry) =>
            '${Uri.encodeQueryComponent(entry.key)}='
            '${Uri.encodeQueryComponent(entry.value)}',
      )
      .join('&');

  static Map<String, Object?> _json(HttpsReply reply) =>
      decodeJsonObject(reply.body ?? '') ?? const {};

  /// No answer is the network. A wrong client is Google refusing it.
  static GoogleFailure _refusal(
    HttpsReply reply,
    Map<String, Object?> answer,
  ) => GoogleFailure(switch ((reply.status, readString(answer, 'error'))) {
    (null, _) => GoogleFailureReason.unreachable,
    (_, 'invalid_client' || 'unauthorized_client') =>
      GoogleFailureReason.clientRefused,
    _ => GoogleFailureReason.refused,
  });
}
