import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/service/service_container.dart';
import '../config/config_keys.dart';
import '../config/service_settings.dart';
import '../config/xray_settings.dart';
import '../config/json_read.dart';

/// `genBaseVars` of the original without the IPsec constants.
/// `$SERVER_IP_ADDRESS` is the typed host, unresolved, as the original passes
/// it for the WireGuard family.
Map<String, String> baseVars({
  required String hostName,
  required DockerContainer container,
  String? primaryDns,
  String? secondaryDns,
}) => baseVarsFor(
  hostName: hostName,
  containerName: container.wireName,
  primaryDns: primaryDns,
  secondaryDns: secondaryDns,
);

/// For service containers, which have no [DockerContainer].
Map<String, String> baseVarsFor({
  required String hostName,
  required String containerName,
  String? primaryDns,
  String? secondaryDns,
}) => {
  r'$REMOTE_HOST': hostName,
  r'$CONTAINER_NAME': containerName,
  r'$DOCKERFILE_FOLDER': '/opt/amnezia/$containerName',
  r'$SERVER_IP_ADDRESS': hostName,
  r'$PRIMARY_SERVER_DNS': primaryDns?.isNotEmpty ?? false
      ? primaryDns!
      : '8.8.8.8',
  r'$SECONDARY_SERVER_DNS': secondaryDns?.isNotEmpty ?? false
      ? secondaryDns!
      : '8.8.4.4',
};

/// `genProtocolVarsForContainer` of the original.
Map<String, String> protocolVars(
  DockerContainer container,
  ProtocolConfig config,
) => switch (container.protocol) {
  VpnProtocol.awg => awgVars(config.server),
  VpnProtocol.wireGuard => wireGuardVars(config.server),
  VpnProtocol.xray => xrayVars(config.server),
  VpnProtocol.ssXray ||
  VpnProtocol.ikev2 ||
  VpnProtocol.openVpn ||
  VpnProtocol.local => const {},
};

Map<String, String> wireGuardVars(Map<String, Object?> server) => {
  r'$WIREGUARD_SUBNET_IP': _value(
    server,
    ConfigKeys.subnetAddress,
    ProtocolDefaults.subnetAddress,
  ),
  r'$WIREGUARD_SUBNET_CIDR': _value(
    server,
    ConfigKeys.subnetCidr,
    ProtocolDefaults.subnetCidr,
  ),
  r'$WIREGUARD_SERVER_PORT': _value(
    server,
    ConfigKeys.port,
    ProtocolDefaults.wireGuardPort,
  ),
};

/// A missing parameter is written empty: the templates drop empty lines, which
/// is how an older AmneziaWG goes without the newer keys.
Map<String, String> awgVars(Map<String, Object?> server) => {
  r'$AWG_SUBNET_IP': _value(
    server,
    ConfigKeys.subnetAddress,
    ProtocolDefaults.subnetAddress,
  ),
  r'$WIREGUARD_SUBNET_CIDR': _value(
    server,
    ConfigKeys.subnetCidr,
    ProtocolDefaults.subnetCidr,
  ),
  r'$AWG_SERVER_PORT': _value(
    server,
    ConfigKeys.port,
    ProtocolDefaults.awgPort,
  ),
  r'$JUNK_PACKET_COUNT': _value(server, ConfigKeys.junkPacketCount, ''),
  r'$JUNK_PACKET_MIN_SIZE': _value(server, ConfigKeys.junkPacketMinSize, ''),
  r'$JUNK_PACKET_MAX_SIZE': _value(server, ConfigKeys.junkPacketMaxSize, ''),
  r'$INIT_PACKET_JUNK_SIZE': _value(server, ConfigKeys.initPacketJunkSize, ''),
  r'$RESPONSE_PACKET_JUNK_SIZE': _value(
    server,
    ConfigKeys.responsePacketJunkSize,
    '',
  ),
  r'$INIT_PACKET_MAGIC_HEADER': _value(
    server,
    ConfigKeys.initPacketMagicHeader,
    '',
  ),
  r'$RESPONSE_PACKET_MAGIC_HEADER': _value(
    server,
    ConfigKeys.responsePacketMagicHeader,
    '',
  ),
  r'$UNDERLOAD_PACKET_MAGIC_HEADER': _value(
    server,
    ConfigKeys.underloadPacketMagicHeader,
    '',
  ),
  r'$TRANSPORT_PACKET_MAGIC_HEADER': _value(
    server,
    ConfigKeys.transportPacketMagicHeader,
    '',
  ),
  r'$COOKIE_REPLY_PACKET_JUNK_SIZE': _value(
    server,
    ConfigKeys.cookieReplyPacketJunkSize,
    '',
  ),
  r'$TRANSPORT_PACKET_JUNK_SIZE': _value(
    server,
    ConfigKeys.transportPacketJunkSize,
    '',
  ),
  r'$SPECIAL_JUNK_1': _value(server, ConfigKeys.specialJunk1, ''),
  r'$SPECIAL_JUNK_2': _value(server, ConfigKeys.specialJunk2, ''),
  r'$SPECIAL_JUNK_3': _value(server, ConfigKeys.specialJunk3, ''),
  r'$SPECIAL_JUNK_4': _value(server, ConfigKeys.specialJunk4, ''),
  r'$SPECIAL_JUNK_5': _value(server, ConfigKeys.specialJunk5, ''),
  r'$PERSISTENT_KEEPALIVE': isAwg3(server)
      ? ProtocolDefaults.awgPersistentKeepAlive
      : ProtocolDefaults.persistentKeepAlive,
  r'$HEADER_PROTECTION_KEY': _value(server, ConfigKeys.headerProtectionKey, ''),
  r'$CONTENT_PADDING_ADDITION': _value(
    server,
    ConfigKeys.contentPaddingAddition,
    '',
  ),
  r'$REKEY_AFTER_TIME': _value(server, ConfigKeys.rekeyAfterTime, ''),
  r'$REKEY_TIMEOUT': _value(server, ConfigKeys.rekeyTimeout, ''),
  r'$REJECT_AFTER_TIME': _value(server, ConfigKeys.rejectAfterTime, ''),
  r'$KEEPALIVE_TIMEOUT': _value(server, ConfigKeys.keepaliveTimeout, ''),
  r'$MAX_HANDSHAKE_ATTEMPTS': _value(
    server,
    ConfigKeys.maxHandshakeAttempts,
    '',
  ),
  r'$RANDOM_TRAILERS': _toggle(server, ConfigKeys.randomTrailers),
  r'$DISABLE_COOKIES': _toggle(server, ConfigKeys.disableCookies),
};

/// `hasAwg3Markers` of the original.
bool isAwg3(Map<String, Object?> server) {
  for (final key in ConfigKeys.awg3Keys) {
    if (_value(server, key, '').isNotEmpty) return true;
  }
  return _isToggleEnabled(_value(server, ConfigKeys.randomTrailers, '')) ||
      _isToggleEnabled(_value(server, ConfigKeys.disableCookies, ''));
}

final RegExp _variable = RegExp(r'\$[A-Z_][A-Z0-9_]*');

/// Leaves unnamed variables alone: the scripts' own shell variables and the
/// template's later `$PRIMARY_DNS` must reach the server untouched.
String replaceVars(String script, Map<String, String> vars) =>
    script.replaceAllMapped(
      _variable,
      (match) => vars[match.group(0)] ?? match.group(0)!,
    );

String _value(Map<String, Object?> json, String key, String fallback) {
  final value = readString(json, key) ?? '';
  return value.isEmpty ? fallback : value;
}

/// Off is written as nothing: `awg0.conf` has no word for it and would reject
/// one.
String _toggle(Map<String, Object?> json, String key) {
  final value = _value(json, key, '');
  return _isToggleEnabled(value) ? value : '';
}

/// `isToggleEnabled` of the original: only absent and «off» are off.
bool _isToggleEnabled(String value) {
  final trimmed = value.trim();
  return trimmed.isNotEmpty && trimmed.toLowerCase() != 'off';
}

/// The rest of the server side goes into `server.json` via the configurator.
/// `$XRAY_UDP_PUBLISH` ends in the space before the line's continuation.
Map<String, String> xrayVars(Map<String, Object?> server) => {
  r'$XRAY_SERVER_PORT': _value(server, ConfigKeys.port, XrayDefaults.port),
  r'$XRAY_UDP_PUBLISH': [
    for (final port in xrayUdpPublished(server)) '-p $port:$port/udp ',
  ].join(),
  r'$XRAY_UDP_PORTS': xrayUdpPublished(server).join(' '),
};

/// `genSftpVars`, `genSocks5ProxyVars`, `genMtProxyVars`, `genTelemtVars` and
/// `genTProxyVars` of the original. The Tor site is decided on the server.
Map<String, String> serviceVars(
  ServiceContainer service,
  Map<String, Object?> settings,
) => switch (service) {
  ServiceContainer.sftp => _sftpVars(settings),
  ServiceContainer.socks5Proxy => _socks5Vars(settings),
  ServiceContainer.mtProxy => _mtProxyVars(settings),
  ServiceContainer.telemt => _telemtVars(settings),
  ServiceContainer.tProxy => _tProxyVars(settings),
  ServiceContainer.torWebsite || ServiceContainer.amneziaDns => const {},
};

Map<String, String> _sftpVars(Map<String, Object?> settings) => {
  r'$SFTP_PORT': servicePort(settings, ServiceDefaults.sftpPort),
  r'$SFTP_USER': _value(
    settings,
    ConfigKeys.userName,
    ServiceDefaults.sftpUserName,
  ),
  r'$SFTP_PASSWORD': _value(settings, ConfigKeys.password, ''),
};

/// 3proxy takes users as a config line, and an empty one turns authentication
/// off. `iponly` rather than `none`, under which 3proxy reads no deny line.
Map<String, String> _socks5Vars(Map<String, Object?> settings) {
  final userName = _value(settings, ConfigKeys.userName, '');
  final password = _value(settings, ConfigKeys.password, '');
  final hasCredentials = userName.isNotEmpty && password.isNotEmpty;
  return {
    r'$SOCKS5_PROXY_PORT': servicePort(settings, ServiceDefaults.socks5Port),
    r'$SOCKS5_USER': hasCredentials ? 'users $userName:CL:$password' : '',
    r'$SOCKS5_AUTH_TYPE': hasCredentials ? 'strong' : 'iponly',
  };
}

/// An empty secret makes the container generate one, which the installer
/// reads back from its startup output.
Map<String, String> _mtProxyVars(Map<String, Object?> settings) {
  final secret = serviceSetting(settings, ServiceSettingKeys.mtProxySecret);
  return {
    r'$MTPROXY_PORT': servicePort(settings, ServiceDefaults.telegramPort),
    r'$MTPROXY_SECRET': secret,
    r'$MTPROXY_REGENERATE_SECRET': secret.isEmpty ? '1' : '0',
    r'$MTPROXY_TAG': serviceSetting(settings, ServiceSettingKeys.mtProxyTag),
    r'$MTPROXY_TRANSPORT_MODE': transportModeOf(
      settings,
      ServiceSettingKeys.mtProxyTransportMode,
    ),
    r'$MTPROXY_TLS_DOMAIN': serviceSetting(
      settings,
      ServiceSettingKeys.mtProxyTlsDomain,
    ),
    r'$MTPROXY_PUBLIC_HOST': serviceSetting(
      settings,
      ServiceSettingKeys.mtProxyPublicHost,
    ),
    r'$MTPROXY_ADDITIONAL_SECRETS': additionalSecrets(
      settings,
      ServiceSettingKeys.mtProxyAdditionalSecrets,
    ).join(','),
    r'$MTPROXY_WORKERS_MODE': serviceSetting(
      settings,
      ServiceSettingKeys.mtProxyWorkersMode,
    ),
    r'$MTPROXY_WORKERS': mtProxyWorkerCount(settings),
    r'$MTPROXY_NAT_ENABLED':
        serviceFlag(settings, ServiceSettingKeys.mtProxyNatEnabled) ? '1' : '0',
    r'$MTPROXY_NAT_INTERNAL_IP': serviceSetting(
      settings,
      ServiceSettingKeys.mtProxyNatInternalIp,
    ),
    r'$MTPROXY_NAT_EXTERNAL_IP': serviceSetting(
      settings,
      ServiceSettingKeys.mtProxyNatExternalIp,
    ),
  };
}

/// Telemt takes the transport as two TOML booleans and no worker count.
Map<String, String> _telemtVars(Map<String, Object?> settings) {
  final secret = serviceSetting(settings, ServiceSettingKeys.telemtSecret);
  final isFakeTls =
      transportModeOf(settings, ServiceSettingKeys.telemtTransportMode) ==
      ServiceDefaults.transportModeFakeTls;
  final natEnabled = serviceFlag(settings, ServiceSettingKeys.telemtNatEnabled);
  final externalIp = serviceSetting(
    settings,
    ServiceSettingKeys.telemtNatExternalIp,
  );
  return {
    r'$TELEMT_TOML_SECURE': isFakeTls ? 'false' : 'true',
    r'$TELEMT_TOML_TLS': isFakeTls ? 'true' : 'false',
    r'$TELEMT_PORT': servicePort(settings, ServiceDefaults.telegramPort),
    r'$TELEMT_SECRET': secret,
    r'$TELEMT_REGENERATE_SECRET': secret.isEmpty ? '1' : '0',
    r'$TELEMT_TAG': serviceSetting(settings, ServiceSettingKeys.telemtTag),
    r'$TELEMT_TLS_DOMAIN': serviceSetting(
      settings,
      ServiceSettingKeys.telemtTlsDomain,
    ),
    r'$TELEMT_PUBLIC_HOST': serviceSetting(
      settings,
      ServiceSettingKeys.telemtPublicHost,
    ),
    r'$TELEMT_USER_NAME': serviceSetting(
      settings,
      ServiceSettingKeys.telemtUserName,
    ),
    r'$TELEMT_USE_MIDDLE_PROXY':
        serviceFlag(settings, ServiceSettingKeys.telemtUseMiddleProxy)
        ? 'true'
        : 'false',
    r'$TELEMT_MASK': serviceFlag(settings, ServiceSettingKeys.telemtMaskEnabled)
        ? 'true'
        : 'false',
    r'$TELEMT_TLS_EMULATION':
        serviceFlag(settings, ServiceSettingKeys.telemtTlsEmulation)
        ? 'true'
        : 'false',
    r'$TELEMT_ADDITIONAL_SECRETS': additionalSecrets(
      settings,
      ServiceSettingKeys.telemtAdditionalSecrets,
    ).join(','),
    r'$TELEMT_MIDDLE_PROXY_NAT_IP': natEnabled ? externalIp : '',
  };
}

Map<String, String> _tProxyVars(Map<String, Object?> settings) {
  final secret = serviceSetting(settings, ServiceSettingKeys.tProxySecret);
  return {
    r'$TPROXY_SECRET': secret,
    r'$TPROXY_REGENERATE_SECRET': secret.isEmpty ? '1' : '0',
    r'$TPROXY_HOSTNAME': serviceSetting(
      settings,
      ServiceSettingKeys.tProxyHostname,
    ),
    r'$TPROXY_ACME_EMAIL': serviceSetting(
      settings,
      ServiceSettingKeys.tProxyAcmeEmail,
    ),
    r'$TPROXY_HTTPS_PORT': servicePort(settings, ServiceDefaults.telegramPort),
    r'$TPROXY_HTTP_PORT': _value(
      settings,
      ServiceSettingKeys.tProxyHttpPort,
      ServiceDefaults.tProxyHttpPort,
    ),
    r'$TPROXY_CARRIER_MODE': _value(
      settings,
      ServiceSettingKeys.tProxyCarrierMode,
      ServiceDefaults.tProxyCarrierMode,
    ),
    r'$TPROXY_WORKERS': _value(
      settings,
      ServiceSettingKeys.tProxyWorkers,
      ServiceDefaults.tProxyWorkers,
    ),
  };
}
