import 'dart:convert';
import 'dart:io';

import '../../app/version.dart';
import '../../core/digest.dart';
import '../../core/errors.dart';
import '../../core/https_url.dart';
import '../../core/ids.dart';
import '../../core/result.dart';
import '../../domain/server/premium_account.dart';
import '../../domain/server/server.dart';
import '../config/config_import.dart';
import '../config/json_read.dart';
import '../config/vpn_link.dart';
import '../install/wireguard_keys.dart';
import 'gateway_transport.dart';

/// How this app names itself to the gateway: under its own name, which the
/// gateway accepted.
const String _clientName = 'Verqis';

const String _privateKeyMarker = r'$WIREGUARD_CLIENT_PRIVATE_KEY';

/// The one 422 that means "no activated subscription". The original compares
/// the whole message, here its digest stands for it.
const String _inactiveMessageDigest =
    '9d7896c7f2586d1410c82211b5ac19493e79fccd83586e77cd89871d1a3e3a4d';

/// What a subscription key says about itself. The authorisation inside it is
/// sent back as it came.
final class PremiumKey {
  const PremiumKey._({
    required this.authorisation,
    required this.serviceType,
    required this.userCountry,
  });

  final Map<String, Object?> authorisation;
  final String serviceType;
  final String? userCountry;

  /// Null for anything but a gateway subscription key (`config_version` 2).
  static PremiumKey? read(String key) {
    final decoded = decodeVpnLink(key);
    if (decoded == null) return null;
    final String text;
    try {
      text = utf8.decode(decoded);
    } on FormatException {
      return null;
    }
    final document = decodeJsonObject(text);
    if (document == null) return null;
    final authorisation = readObject(document, 'auth_data');
    final config = readObject(document, 'api_config');
    final serviceType = readString(config, 'service_type');
    if (readInt(document, 'config_version') != 2 ||
        authorisation.isEmpty ||
        serviceType == null) {
      return null;
    }
    return PremiumKey._(
      authorisation: authorisation,
      serviceType: serviceType,
      userCountry: readString(config, 'user_country_code'),
    );
  }
}

/// A config the gateway issued to this device, read as a server.
final class PremiumIssued {
  const PremiumIssued({required this.server, this.accessExpiresAt});

  final Server server;
  final DateTime? accessExpiresAt;
}

/// The state of the subscription as this device reports it with a renewal.
enum PremiumStanding {
  active('active'),
  endsSoon('expire_soon'),
  ended('expired');

  const PremiumStanding(this.wire);

  final String wire;
}

/// The Amnezia Gateway, spoken to as the Amnezia app speaks to it.
final class PremiumGateway {
  PremiumGateway(
    this._transport, {
    String? os,
    String Function()? language,
    this.version = appVersion,
  }) : _os = os ?? Platform.operatingSystem,
       _language =
           language ?? (() => Platform.localeName.split(RegExp('[_-]')).first);

  final GatewayTransport _transport;
  final String _os;
  final String Function() _language;

  /// The gateway refuses to issue to a version it takes for an outdated one.
  final String version;

  Future<Result<PremiumAccount>> account(String key, String installation) =>
      _read(
        key,
        installation,
        'v1/account_info',
        (subscription) => {'cli_version': version},
        (body) => switch (_readPremiumAccount(body)) {
          final account? => Result.success(account),
          null => const Result.failure(
            PremiumFailure(PremiumFailureReason.unavailable),
          ),
        },
      );

  /// Spends this installation's device slot when it holds none, a second
  /// issue replaces the first. Never repeated, as an answer lost after the
  /// request left may already have spent the slot.
  Future<Result<PremiumIssued>> issue(
    String key,
    String installation, {
    required String country,
    required PremiumProtocol protocol,
    bool again = false,
    bool connecting = false,
  }) async {
    final subscription = PremiumKey.read(key);
    if (subscription == null) return _rejected();
    final WireGuardKeyPair? keys = switch (protocol) {
      PremiumProtocol.awg => await generateWireGuardKeyPair(),
      PremiumProtocol.vless => null,
    };
    final response = await _transport.post('v1/config', {
      ..._common(subscription, installation),
      'server_country_code': country,
      'service_protocol': protocol.wire,
      'public_key': keys?.publicKey ?? newUuid(),
      if (connecting) 'is_connect_event': true,
    }, again: again);
    return switch (_verdict(response, repeatable: false)) {
      _Done(:final body) => _issued(body, protocol, keys?.privateKey),
      _Refused(:final failure) => Result.failure(failure),
    };
  }

  /// [device] is another installation of the subscription, this one when null.
  /// Gone already counts as revoked.
  Future<Result<void>> revoke(
    String key,
    String installation, {
    required String country,
    String? device,
  }) async {
    final subscription = PremiumKey.read(key);
    if (subscription == null) return _rejected();
    final verdict = _verdict(
      await _transport.post('v1/revoke_config', {
        ..._common(subscription, installation),
        'server_country_code': country,
        'installation_uuid': ?device,
      }, again: true),
      repeatable: true,
      goneIsDone: true,
    );
    return switch (verdict) {
      _Done() => const Result.success(null),
      _Refused(:final failure) => Result.failure(failure),
    };
  }

  /// An AmneziaWG file of [country] for another client, as a router. It
  /// takes a device slot of its own and replaces the file issued for the
  /// country before. Never repeated, as an issue.
  Future<Result<String>> routerFile(
    String key,
    String installation, {
    required String country,
  }) async {
    final subscription = PremiumKey.read(key);
    if (subscription == null) return _rejected();
    final keys = await generateWireGuardKeyPair();
    final response = await _transport.post('v1/native_config', {
      ..._common(subscription, installation),
      'server_country_code': country,
      'service_protocol': PremiumProtocol.awg.wire,
      'public_key': keys.publicKey,
    });
    return switch (_verdict(response, repeatable: false)) {
      _Done(:final body) => _routerFile(body, keys.privateKey),
      _Refused(:final failure) => Result.failure(failure),
    };
  }

  /// Gone already counts as revoked.
  Future<Result<void>> revokeRouterFile(
    String key,
    String installation, {
    required String country,
  }) async {
    final subscription = PremiumKey.read(key);
    if (subscription == null) return _rejected();
    final verdict = _verdict(
      await _transport.post('v1/revoke_native_config', {
        ..._common(subscription, installation),
        'server_country_code': country,
        'service_protocol': PremiumProtocol.awg.wire,
      }, again: true),
      repeatable: true,
      goneIsDone: true,
    );
    return switch (verdict) {
      _Done() => const Result.success(null),
      _Refused(:final failure) => Result.failure(failure),
    };
  }

  /// Only an `https` link is taken.
  Future<Result<Uri>> renewalLink(
    String key,
    String installation,
    PremiumStanding standing,
  ) => _read(
    key,
    installation,
    'v1/renewal_link',
    (subscription) => {
      'cli_version': version,
      'subscription_status': standing.wire,
    },
    (body) => switch (httpsUrl(readString(body, 'renewal_url') ?? '')) {
      final url? => Result.success(url),
      null => const Result.failure(_unavailable),
    },
  );

  Future<Result<T>> _read<T>(
    String key,
    String installation,
    String path,
    Map<String, Object?> Function(PremiumKey) extra,
    Result<T> Function(Map<String, Object?>) read,
  ) async {
    final subscription = PremiumKey.read(key);
    if (subscription == null) return _rejected();
    final verdict = _verdict(
      await _transport.post(path, {
        ..._common(subscription, installation),
        ...extra(subscription),
      }, again: true),
      repeatable: true,
    );
    return switch (verdict) {
      _Done(:final body) => read(body),
      _Refused(:final failure) => Result.failure(failure),
    };
  }

  Map<String, Object?> _common(PremiumKey subscription, String installation) =>
      {
        'os_version': _os,
        'app_version': version,
        'cli_name': _clientName,
        'installation_uuid': installation,
        if (_language() case final language when language.isNotEmpty)
          'app_language': language,
        'distribution': 'github',
        'service_type': subscription.serviceType,
        'user_country_code': ?subscription.userCountry,
        'auth_data': subscription.authorisation,
      };
}

const PremiumFailure _unavailable = PremiumFailure(
  PremiumFailureReason.unavailable,
);

const PremiumFailure _unreached = PremiumFailure(
  PremiumFailureReason.unreached,
);

Result<T> _rejected<T>() =>
    const Result.failure(PremiumFailure(PremiumFailureReason.keyRejected));

/// The tunnel part of the answer, its private key put in, checked to be the
/// protocol asked for before anything is replaced with it.
Result<PremiumIssued> _issued(
  Map<String, Object?> body,
  PremiumProtocol protocol,
  String? privateKey,
) {
  final decoded = decodeVpnLink(readString(body, 'config') ?? '');
  if (decoded == null) return const Result.failure(_unavailable);
  var text = utf8.decode(decoded, allowMalformed: true);
  if (privateKey != null) {
    if (!text.contains(_privateKeyMarker)) {
      return const Result.failure(_unavailable);
    }
    text = text.replaceAll(_privateKeyMarker, privateKey);
  }
  final document = decodeJsonObject(text);
  if (document == null) return const Result.failure(_unavailable);
  final expires = DateTime.tryParse(
    readString(
          readObject(readObject(document, 'api_config'), 'public_key'),
          'expires_at',
        ) ??
        '',
  );
  final tunnel = {...document}
    ..remove('api_config')
    ..remove('auth_data')
    ..remove('api_key');
  final Server server;
  switch (importConfigFromText(jsonEncode(tunnel))) {
    case Failure(:final failure):
      return Result.failure(failure);
    case Success(:final value):
      server = value.server;
  }
  final wanted = protocol.container;
  if (server.containers.length != 1 ||
      server.containers.single.containerName != wanted) {
    return const Result.failure(_unavailable);
  }
  return Result.success(
    PremiumIssued(server: server, accessExpiresAt: expires),
  );
}

/// The file as the gateway wrote it, plain or as a `vpn://` link, with this
/// device's key put in and every line that names the subscription key taken
/// out: that key opens the whole subscription, not one router.
Result<String> _routerFile(Map<String, Object?> body, String privateKey) {
  final config = (readString(body, 'config') ?? '').trim();
  final text = config.toLowerCase().startsWith('vpn://')
      ? switch (decodeVpnLink(config)) {
          final decoded? => utf8.decode(decoded, allowMalformed: true),
          null => '',
        }
      : config;
  if (!text.contains('[Interface]') || !text.contains(_privateKeyMarker)) {
    return const Result.failure(_unavailable);
  }
  final file = text
      .replaceAll(_privateKeyMarker, privateKey)
      .split('\n')
      .where((line) => !line.toLowerCase().contains('vpn://'))
      .join('\n')
      .trim();
  return Result.success('$file\n');
}

sealed class _Verdict {
  const _Verdict();
}

final class _Done extends _Verdict {
  const _Done(this.body);

  final Map<String, Object?> body;
}

final class _Refused extends _Verdict {
  const _Refused(this.failure);

  final PremiumFailure failure;
}

/// The original's classification of the gateway's `http_status`, in this
/// app's reasons. [goneIsDone] for a revoke: nothing to revoke is revoked.
_Verdict _verdict(
  GatewayResponse response, {
  required bool repeatable,
  bool goneIsDone = false,
}) => switch (response) {
  GatewayAnswered(sealed: false) when !repeatable => const _Refused(
    PremiumFailure(PremiumFailureReason.outcomeUnknown),
  ),
  GatewayAnswered(sealed: false) => const _Refused(_unreached),
  GatewayUnreached(sent: true) when !repeatable => const _Refused(
    PremiumFailure(PremiumFailureReason.outcomeUnknown),
  ),
  GatewayUnreached() => const _Refused(_unreached),
  GatewayAnswered(:final status, :final body) when status ~/ 100 == 2 => _Done(
    body,
  ),
  GatewayAnswered(status: 404) when goneIsDone => const _Done({}),
  GatewayAnswered(status: 404) => const _Refused(
    PremiumFailure(PremiumFailureReason.keyRejected),
  ),
  GatewayAnswered(status: 409) => const _Refused(
    PremiumFailure(PremiumFailureReason.forbidden),
  ),
  GatewayAnswered(status: 402, :final body)
      when body.containsKey('captcha_id') ||
          body.containsKey('captcha_image') ||
          _says(body, 'captcha') ||
          _says(body, 'rate_limit_exceeded') =>
    const _Refused(PremiumFailure(PremiumFailureReason.rateLimited)),
  GatewayAnswered(status: 402) => const _Refused(
    PremiumFailure(PremiumFailureReason.inactive),
  ),
  GatewayAnswered(status: 422, :final message)
      when sha256Hex(utf8.encode(message.trim())) == _inactiveMessageDigest =>
    const _Refused(PremiumFailure(PremiumFailureReason.inactive)),
  GatewayAnswered(status: 429) => const _Refused(
    PremiumFailure(PremiumFailureReason.rateLimited),
  ),
  GatewayAnswered(status: 501) => const _Refused(
    PremiumFailure(PremiumFailureReason.updateRequired),
  ),
  GatewayAnswered() when !repeatable => const _Refused(
    PremiumFailure(PremiumFailureReason.outcomeUnknown),
  ),
  GatewayAnswered() => const _Refused(_unavailable),
};

bool _says(Map<String, Object?> body, String fragment) =>
    (readString(body, 'message') ?? '').toLowerCase().contains(fragment);

/// `account_info`, or null when no country list is in it.
PremiumAccount? _readPremiumAccount(Map<String, Object?> fields) {
  if (fields['available_countries'] is! List) return null;
  final support = readObject(fields, 'support_info');
  String? named(String field) => switch (readString(support, field)?.trim()) {
    final value? when value.isNotEmpty => value,
    _ => null,
  };
  return PremiumAccount(
    plan: readString(fields, 'display_name'),
    endsAt: DateTime.tryParse(
      readString(fields, 'subscription_end_date') ?? '',
    ),
    activeDevices: readInt(fields, 'active_device_count'),
    maxDevices: readInt(fields, 'max_device_count'),
    countries: [
      for (final entry in readObjectList(fields, 'available_countries'))
        if ((
              readString(entry, 'server_country_code'),
              readString(entry, 'server_country_name'),
            )
            case (final code?, final name?))
          PremiumCountry(
            code: code,
            name: name,
            flag: readString(entry, 'server_country_code_l10n'),
            protocols: readStringList(entry, 'available_protocols'),
          ),
    ],
    issued: [
      for (final entry in readObjectList(fields, 'issued_configs'))
        if (readString(entry, 'server_country_code') case final code?)
          PremiumIssue(
            code: code,
            name: readString(entry, 'server_country_name'),
            downloadedAt: DateTime.tryParse(
              readString(entry, 'last_downloaded') ?? '',
            ),
            updatedAt: DateTime.tryParse(
              readString(entry, 'worker_last_updated') ?? '',
            ),
            kind: readString(entry, 'source_type'),
            installation: readString(entry, 'installation_uuid'),
            os: readString(entry, 'os_version'),
          ),
    ],
    renewable: readBool(fields, 'is_renewal_available') ?? false,
    support: PremiumSupport(
      telegram: named('telegram'),
      email: named('email'),
      website: named('website'),
      websiteName: named('website_name'),
    ),
  );
}
