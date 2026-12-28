import '../../domain/service/service_container.dart';
import 'config_keys.dart';
import 'json_read.dart';

/// Keyed as the original's `protocolConstants.h`. Settings stay a raw map so
/// unmodelled keys survive export. Reads fall back to the original's defaults.
abstract final class ServiceSettingKeys {
  /// SFTP and SOCKS5 both use the shared `port`, `userName` and `password`.
  static const String site = 'site';

  static const String mtProxySecret = 'mtproxy_secret';
  static const String mtProxyTag = 'mtproxy_tag';
  static const String mtProxyTgLink = 'mtproxy_tg_link';
  static const String mtProxyTmeLink = 'mtproxy_tme_link';
  static const String mtProxyIsEnabled = 'mtproxy_is_enabled';
  static const String mtProxyPublicHost = 'mtproxy_public_host';
  static const String mtProxyTransportMode = 'mtproxy_transport_mode';
  static const String mtProxyTlsDomain = 'mtproxy_tls_domain';
  static const String mtProxyAdditionalSecrets = 'mtproxy_additional_secrets';
  static const String mtProxyWorkers = 'mtproxy_workers';
  static const String mtProxyWorkersMode = 'mtproxy_workers_mode';
  static const String mtProxyNatEnabled = 'mtproxy_nat_enabled';
  static const String mtProxyNatInternalIp = 'mtproxy_nat_internal_ip';
  static const String mtProxyNatExternalIp = 'mtproxy_nat_external_ip';

  static const String telemtSecret = 'telemt_secret';
  static const String telemtTag = 'telemt_tag';
  static const String telemtTgLink = 'telemt_tg_link';
  static const String telemtTmeLink = 'telemt_tme_link';
  static const String telemtIsEnabled = 'telemt_is_enabled';
  static const String telemtPublicHost = 'telemt_public_host';
  static const String telemtTransportMode = 'telemt_transport_mode';
  static const String telemtTlsDomain = 'telemt_tls_domain';
  static const String telemtMaskEnabled = 'telemt_mask_enabled';
  static const String telemtTlsEmulation = 'telemt_tls_emulation';
  static const String telemtUseMiddleProxy = 'telemt_use_middle_proxy';
  static const String telemtUserName = 'telemt_user_name';
  static const String telemtAdditionalSecrets = 'telemt_additional_secrets';
  static const String telemtNatEnabled = 'telemt_nat_enabled';
  static const String telemtNatInternalIp = 'telemt_nat_internal_ip';
  static const String telemtNatExternalIp = 'telemt_nat_external_ip';

  /// Written by the original but read by no Telemt script. Kept so documents
  /// keep them, off the screen as they have no effect.
  static const String telemtWorkers = 'telemt_workers';
  static const String telemtWorkersMode = 'telemt_workers_mode';

  /// TProxy keeps its HTTPS port under the shared `port`.
  static const String tProxySecret = 'tproxy_secret';
  static const String tProxyHostname = 'tproxy_hostname';
  static const String tProxyAcmeEmail = 'tproxy_acme_email';
  static const String tProxyHttpPort = 'tproxy_http_port';
  static const String tProxyTgLink = 'tproxy_tg_link';
  static const String tProxyTmeLink = 'tproxy_tme_link';
  static const String tProxyIsEnabled = 'tproxy_is_enabled';

  /// Off the screen: the defaults are what the original's wizard installs.
  static const String tProxyCarrierMode = 'tproxy_carrier_mode';
  static const String tProxyWorkers = 'tproxy_workers';
}

/// The original's `protocolConstants.h`.
abstract final class ServiceDefaults {
  static const String sftpPort = '222';
  static const String sftpUserName = 'sftp_user';

  static const String socks5Port = '38080';
  static const String socks5UserName = 'proxy_user';

  static const String telegramPort = '443';
  static const String tlsDomain = 'googletagmanager.com';
  static const String telemtUserName = 'amnezia';

  static const String transportModeStandard = 'standard';
  static const String transportModeFakeTls = 'faketls';

  static const String workersModeAuto = 'auto';
  static const String workersModeManual = 'manual';
  static const String workers = '2';

  static const String tProxyHttpPort = '80';
  static const String tProxyCarrierMode = 'https';
  static const String tProxyWorkers = '1';

  /// mtproto-proxy loses connectivity at twenty workers and above.
  static const int mtProxyMaxWorkers = 19;
  static const int telemtMaxWorkers = 32;
  static const int tProxyMaxWorkers = 32;

  /// The container reads the word verbatim.
  static const List<String> tProxyCarrierModes = <String>[
    'https',
    'https-lanes',
    'websocket',
    'websocket-lanes',
  ];

  /// The only length @MTProxybot hands out.
  static const int botTagHexLength = 32;

  static const Map<String, String> byKey = <String, String>{
    ServiceSettingKeys.mtProxyTransportMode: transportModeStandard,
    ServiceSettingKeys.mtProxyTlsDomain: tlsDomain,
    ServiceSettingKeys.mtProxyWorkersMode: workersModeAuto,
    ServiceSettingKeys.mtProxyWorkers: workers,
    ServiceSettingKeys.telemtTransportMode: transportModeStandard,
    ServiceSettingKeys.telemtTlsDomain: tlsDomain,
    ServiceSettingKeys.telemtUserName: telemtUserName,
    ServiceSettingKeys.tProxyHttpPort: tProxyHttpPort,
    ServiceSettingKeys.tProxyCarrierMode: tProxyCarrierMode,
    ServiceSettingKeys.tProxyWorkers: tProxyWorkers,
  };

  /// The only flags the original initialises to true. An absent key is off.
  static const Set<String> flagsOnByDefault = <String>{
    ServiceSettingKeys.telemtMaskEnabled,
    ServiceSettingKeys.telemtUseMiddleProxy,
  };
}

/// Falls back to what the original would use.
String serviceSetting(Map<String, Object?> settings, String key) =>
    readString(settings, key) ?? ServiceDefaults.byKey[key] ?? '';

/// This port writes booleans, documents written elsewhere use strings.
bool serviceFlag(Map<String, Object?> settings, String key) =>
    switch (settings[key]) {
      final bool flag => flag,
      'true' || '1' || 'on' => true,
      'false' || '0' || 'off' => false,
      _ => ServiceDefaults.flagsOnByDefault.contains(key),
    };

String servicePort(Map<String, Object?> settings, String fallback) =>
    readString(settings, ConfigKeys.port) ?? fallback;

/// One comma-separated string, as the scripts take it.
List<String> additionalSecrets(Map<String, Object?> settings, String key) => [
  for (final secret in serviceSetting(settings, key).split(','))
    if (secret.trim().isNotEmpty) secret.trim(),
];

/// Anything but fake TLS reads as standard: the screen has two choices.
String transportModeOf(Map<String, Object?> settings, String key) {
  final mode = serviceSetting(settings, key);
  return mode == ServiceDefaults.transportModeFakeTls
      ? mode
      : ServiceDefaults.transportModeStandard;
}

/// In automatic mode fake TLS runs single-process: any worker count breaks it.
String mtProxyWorkerCount(Map<String, Object?> settings) {
  final mode = serviceSetting(settings, ServiceSettingKeys.mtProxyWorkersMode);
  if (mode == ServiceDefaults.workersModeManual) {
    return serviceSetting(settings, ServiceSettingKeys.mtProxyWorkers);
  }
  final transport = transportModeOf(
    settings,
    ServiceSettingKeys.mtProxyTransportMode,
  );
  return transport == ServiceDefaults.transportModeFakeTls ? '0' : '2';
}

/// `t.me` resolves to nothing where these proxies are used, so the links the
/// scripts print are rewritten to this host.
const String telegramLinkHost = 'https://telegram.me';

final RegExp _hostname = RegExp(r'^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$');
final RegExp _email = RegExp(
  r'^[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$',
);

/// The original's TProxy `isValidHostname`.
bool isTProxyHostname(String value) =>
    value.contains('.') && _hostname.hasMatch(value);

/// The original's `isValidAcmeEmail`.
bool isAcmeEmail(String value) => _email.hasMatch(value.trim());

/// TProxy's configure script stops without a domain and an e-mail.
bool canInstallService(
  ServiceContainer service,
  Map<String, Object?> settings,
) => switch (service) {
  ServiceContainer.tProxy =>
    isTProxyHostname(
          serviceSetting(settings, ServiceSettingKeys.tProxyHostname),
        ) &&
        isAcmeEmail(
          serviceSetting(settings, ServiceSettingKeys.tProxyAcmeEmail),
        ) &&
        isTProxyWorkers(
          serviceSetting(settings, ServiceSettingKeys.tProxyWorkers),
        ),
  ServiceContainer.sftp ||
  ServiceContainer.socks5Proxy ||
  ServiceContainer.mtProxy ||
  ServiceContainer.telemt ||
  ServiceContainer.torWebsite ||
  ServiceContainer.amneziaDns => true,
};

bool isTProxyWorkers(String text) {
  final count = int.tryParse(text.trim());
  return count != null &&
      count >= 1 &&
      count <= ServiceDefaults.tProxyMaxWorkers;
}

/// The original's `rebuildTProxyLinksIfNeeded`. The link names no port: the
/// client side is always HTTPS on 443.
Map<String, Object?> tProxyLinks(Map<String, Object?> settings) {
  final host = serviceSetting(settings, ServiceSettingKeys.tProxyHostname);
  final secret = serviceSetting(settings, ServiceSettingKeys.tProxySecret);
  if (host.isEmpty || secret.isEmpty) return const {};
  final query = 'server=$host&secret=$secret';
  return {
    ServiceSettingKeys.tProxyTgLink: 'tg://webproxy?$query',
    ServiceSettingKeys.tProxyTmeLink: '$telegramLinkHost/webproxy?$query',
  };
}
