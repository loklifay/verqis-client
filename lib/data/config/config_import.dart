import 'dart:convert';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../install/dns_configurator.dart';
import 'awg_compact_key.dart';
import 'awg_settings.dart';
import 'config_keys.dart';
import 'ikev2_import.dart';
import 'json_read.dart';
import 'malicious_config.dart';
import 'qt_compression.dart';
import 'saved_xray_sets.dart';
import 'server_codec.dart';
import 'vpn_link.dart';
import 'wireguard_conf.dart';
import 'wireguard_link.dart';
import 'xray_balancer.dart';
import 'xray_links.dart';
import 'xray_outbound_migration.dart';
import 'xray_reality.dart';
import 'xray_support.dart';
import 'xray_udp_masks.dart';

/// The original's `ConfigTypes`.
enum ImportedConfigFormat {
  amnezia,
  wireGuard,
  xray,
  strongSwan,
  openVpn,
  backup,
  xraySet,
  invalid,
}

@immutable
final class ImportedConfig {
  const ImportedConfig({
    required this.server,
    required this.format,
    this.warning,
    this.wantsNoVerification = false,
  });

  final Server server;
  final ImportedConfigFormat format;
  final MaliciousConfigWarning? warning;

  /// See [XrayLink.wantsNoVerification].
  final bool wantsNoVerification;
}

/// Accepts a `vpn://` link, an Amnezia JSON document or a native `wg0.conf`.
Result<ImportedConfig> importConfigFromText(String text) {
  var payload = text.trim();
  if (payload.isEmpty) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }

  // Share links first: their base64 body would otherwise pass as `vpn://`.
  if (isXrayLink(payload)) return _fromXrayLink(payload);
  if (wireGuardLinkConf(payload) case final link?) {
    return _fromWireGuardLink(link);
  }
  if (_foreignLinkScheme(payload) case final scheme?) {
    return Result.failure(
      ConfigFailure(ConfigFailureReason.unsupportedProtocol, detail: scheme),
    );
  }
  if (_shadowsocksExtra(payload) case final refusal?) {
    return Result.failure(refusal);
  }

  var format = detectConfigFormat(payload);
  if (format == ImportedConfigFormat.invalid) {
    final decoded = decodeVpnLink(payload);
    if (decoded == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
    }
    payload = _decodeUtf8(decoded);
    format = detectConfigFormat(payload);
  }

  return switch (format) {
    ImportedConfigFormat.backup => const Result.failure(
      ConfigFailure(ConfigFailureReason.backupFile),
    ),
    ImportedConfigFormat.xraySet => const Result.failure(
      ConfigFailure(ConfigFailureReason.xraySetFile),
    ),
    ImportedConfigFormat.wireGuard => _fromWireGuardConf(payload),
    ImportedConfigFormat.amnezia => _fromAmneziaJson(payload),
    ImportedConfigFormat.xray => _fromXrayDocument(payload),
    ImportedConfigFormat.strongSwan => _fromStrongSwanProfile(payload),

    ImportedConfigFormat.openVpn => const Result.failure(
      ConfigFailure(ConfigFailureReason.unsupportedProtocol),
    ),
    ImportedConfigFormat.invalid => const Result.failure(
      ConfigFailure(ConfigFailureReason.malformed),
    ),
  };
}

/// An Amnezia document compressed as `vpn://` does, or plain native config.
Result<ImportedConfig> importConfigFromBytes(List<int> payload) {
  final text = _decodeUtf8(qUncompress(payload) ?? payload);
  if (text.isEmpty) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  return importConfigFromText(text);
}

/// Order follows the original: probes overlap, and an Amnezia document that
/// mentions `[Interface]` must still read as Amnezia.
ImportedConfigFormat detectConfigFormat(String config) {
  if (config.contains('Servers/serversList')) {
    return ImportedConfigFormat.backup;
  }
  if (config.contains(ConfigKeys.containers) ||
      config.contains(_apiKey) ||
      config.contains(_authData) ||
      (config.contains(ConfigKeys.hostName) &&
          config.contains(ConfigKeys.userName) &&
          config.contains(ConfigKeys.password))) {
    return ImportedConfigFormat.amnezia;
  }
  if (config.contains('[Interface]') && config.contains('[Peer]')) {
    return ImportedConfigFormat.wireGuard;
  }
  if (config.contains('inbounds') && config.contains('outbounds')) {
    return ImportedConfigFormat.xray;
  }
  if (config.contains(StrongSwanKeys.remote)) {
    if (decodeJsonObject(config) case final json?
        when isStrongSwanProfile(json)) {
      return ImportedConfigFormat.strongSwan;
    }
  }
  if (config.contains('client') &&
      (config.contains('dev tun') || config.contains('dev tap'))) {
    return ImportedConfigFormat.openVpn;
  }
  if (decodeJsonObject(config) case final json? when isXraySetFile(json)) {
    return ImportedConfigFormat.xraySet;
  }
  return ImportedConfigFormat.invalid;
}

/// Share links of protocols no engine here carries, as sing-box and mihomo
/// providers mix them into subscriptions. `hysteria` is version 1, which the
/// core refuses.
const Set<String> _foreignLinkSchemes = {
  'tuic',
  'anytls',
  'naive+https',
  'naive+quic',
  'hysteria',
  'juicity',
  'ssr',
  'mieru',
  'mierus',
};

String? _foreignLinkScheme(String text) {
  final end = text.indexOf('://');
  if (end <= 0) return null;
  final scheme = text.substring(0, end).toLowerCase();
  return _foreignLinkSchemes.contains(scheme) ? scheme : null;
}

final RegExp _shadowsocksPlugin = RegExp(r'[?&]plugin=([^&#;]*)');

final RegExp _shadowsocksPrefix = RegExp(r'[?&]prefix=');

/// A SIP003 plugin or Outline's salt prefix: what keeps an `ss://` link from
/// being an XRay outbound.
ConfigFailure? _shadowsocksExtra(String text) {
  if (!text.toLowerCase().startsWith('ss://')) return null;
  if (_shadowsocksPlugin.firstMatch(text) case final match?) {
    return ConfigFailure(
      ConfigFailureReason.shadowsocksPlugin,
      detail: _pluginName(match.group(1) ?? ''),
    );
  }
  return _shadowsocksPrefix.hasMatch(text)
      ? const ConfigFailure(
          ConfigFailureReason.unsupportedXrayFeature,
          detail: 'prefix',
        )
      : null;
}

/// `obfs-local;obfs=http` names `obfs-local`.
String _pluginName(String raw) {
  try {
    return Uri.decodeQueryComponent(raw).split(';').first;
  } on ArgumentError {
    return raw;
  }
}

const String _apiKey = 'api_key';
const String _authData = 'auth_data';

Result<ImportedConfig> _fromXrayLink(String text) {
  final link = parseXrayLink(text);
  if (link == null) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  final unsupported = unsupportedXrayFeature(link.document);
  if (unsupported != null) return _unsupported(unsupported);
  final invalid = invalidRealityParameter(link.document);
  if (invalid != null) return _invalid(invalid);
  final imported = _build(_xrayServerJson(link), ImportedConfigFormat.xray);
  return _engineAccepts(
    ImportedConfig(
      server: imported.server,
      format: imported.format,
      warning: imported.warning,
      wantsNoVerification: link.wantsNoVerification,
    ),
  );
}

/// Refused at import rather than failing at the first connection.
Result<ImportedConfig> _unsupported(XrayUnsupported feature) => Result.failure(
  ConfigFailure(
    feature.removedUpstream
        ? ConfigFailureReason.xrayFeatureRemovedUpstream
        : ConfigFailureReason.unsupportedXrayFeature,
    detail: feature.feature,
  ),
);

Result<ImportedConfig> _invalid(XrayBadParameter parameter) => Result.failure(
  ConfigFailure(
    ConfigFailureReason.invalidXrayParameter,
    detail: parameter.parameter,
  ),
);

/// Kept as a third-party container, but for the routing of a balancer and the
/// servers, which move into the settings.
Result<ImportedConfig> _fromXrayDocument(String text) {
  final decoded = decodeJsonObject(text);
  if (decoded == null || readObjectList(decoded, _outbounds).isEmpty) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  final unsupported = unsupportedXrayFeature(decoded);
  if (unsupported != null) return _unsupported(unsupported);
  final invalid = invalidRealityParameter(decoded);
  if (invalid != null) return _invalid(invalid);
  final document = withCurrentProxies(
    withUdpHopMasks(withBalancerOnly(decoded)),
  );
  return _engineAccepts(
    _build(
      _xrayServerJson(
        XrayLink(
          document: document,
          hostName: _addressOf(document) ?? '',
          isShadowSocks: false,
        ),
      ),
      ImportedConfigFormat.xray,
    ),
  );
}

/// Third-party, so nothing tries to reconfigure it over SSH.
Map<String, Object?> _xrayServerJson(XrayLink link) {
  final container = link.isShadowSocks
      ? DockerContainer.ssXray
      : DockerContainer.xray;
  final json = <String, Object?>{
    ConfigKeys.containers: <Object?>[
      <String, Object?>{
        ConfigKeys.container: container.wireName,
        container.protocol.wireName: <String, Object?>{
          ConfigKeys.isThirdPartyConfig: true,
          ConfigKeys.lastConfig: jsonEncode(link.document),
        },
      },
    ],
    ConfigKeys.defaultContainer: container.wireName,
    ConfigKeys.hostName: link.hostName,
  };
  writeIfPresent(json, ConfigKeys.description, link.name);
  return json;
}

const String _outbounds = 'outbounds';

String? _addressOf(Map<String, Object?> document) {
  for (final outbound in readObjectList(document, _outbounds)) {
    final address = readString(readObject(outbound, 'settings'), 'address');
    if (address != null) return address;
  }
  return null;
}

Result<ImportedConfig> _fromWireGuardLink(Result<WireGuardLinkConf> link) =>
    switch (link) {
      Failure(:final failure) => Result.failure(failure),
      Success(value: (:final conf, :final name)) => switch (_fromWireGuardConf(
        conf,
      )) {
        Success(:final value) when name != null => Result.success(
          ImportedConfig(
            server: value.server.copyWith(name: name),
            format: value.format,
            warning: value.warning,
          ),
        ),
        final imported => imported,
      },
    };

Result<ImportedConfig> _fromWireGuardConf(String text) =>
    switch (parseWireGuardConf(text)) {
      Success(:final value) => _engineAccepts(
        _build(value, ImportedConfigFormat.wireGuard),
      ),
      Failure(:final failure) => Result.failure(failure),
    };

/// The text a `.conf` import was made from. Null for a config this app issued.
String? importedConfOf(ContainerConfig container) {
  final config = container.protocolConfig;
  if (config is! AwgProtocolConfig && config is! WireGuardProtocolConfig) {
    return null;
  }
  if (readBool(config.server, ConfigKeys.isThirdPartyConfig) != true) {
    return null;
  }
  return readString(config.client, ConfigKeys.config);
}

/// [text] read as if it had been imported in place of the file behind
/// [containerName].
Result<Server> withEditedConf(
  Server server,
  String containerName,
  String text,
) {
  final Map<String, Object?> json;
  switch (parseWireGuardConf(text)) {
    case Success(:final value):
      json = value;
    case Failure(:final failure):
      return Result.failure(failure);
  }
  final parsed = decodeServer(id: server.id, json: json);
  if (_awgSettingRefused(parsed) case final failure?) {
    return Result.failure(failure);
  }
  final edited = parsed.containers.single;
  if (edited.containerName != containerName) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.editChangedProtocol),
    );
  }
  final existing = server.containers
      .where((container) => container.containerName == containerName)
      .firstOrNull;
  if (existing == null) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
  }
  return Result.success(
    withResolverTheKeyNames(
      server.withEditedFile(
        hostName: parsed.hostName,
        container: existing.copyWith(protocolConfig: edited.protocolConfig),
        dns1: parsed.dns1,
        dns2: parsed.dns2,
      ),
    ),
  );
}

Result<ImportedConfig> _fromStrongSwanProfile(String text) {
  final json = decodeJsonObject(text);
  if (json == null) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  return switch (strongSwanServerJson(json)) {
    Success(:final value) => Result.success(
      _build(value, ImportedConfigFormat.strongSwan),
    ),
    Failure(:final failure) => Result.failure(failure),
  };
}

Result<ImportedConfig> _fromAmneziaJson(String text) {
  final decoded = decodeJsonObject(text);
  if (decoded == null) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  if (!isSupportedFormatVersion(decoded)) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.unsupportedVersion),
    );
  }
  if (decoded.containsKey(_apiKey) || decoded.containsKey(_authData)) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.subscriptionNotSupported),
    );
  }
  if (!decoded.containsKey(ConfigKeys.containers)) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  return _engineAccepts(
    _build(completeKeyDocument(decoded), ImportedConfigFormat.amnezia),
  );
}

ImportedConfig _build(Map<String, Object?> json, ImportedConfigFormat format) {
  final server = withResolverTheKeyNames(
    decodeServer(id: newServerId(), json: json),
  );
  return ImportedConfig(
    server: server,
    format: format,
    warning: inspectForMaliciousStrings(server),
  );
}

Result<ImportedConfig> _engineAccepts(ImportedConfig imported) =>
    switch (_awgSettingRefused(imported.server) ??
    _crowdedXray(imported.server)) {
      final failure? => Result.failure(failure),
      null => Result.success(imported),
    };

/// Told at import: the core takes one server, and one user, per outbound.
ConfigFailure? _crowdedXray(Server server) {
  for (final container in server.containers) {
    final client = switch (container.protocolConfig) {
      XrayProtocolConfig(:final clientConfig?) => clientConfig,
      _ => null,
    };
    if (client == null) continue;
    for (final text in [client.nativeConfig, ...client.entrances.values]) {
      final document = decodeJsonObject(text);
      final list = document == null ? null : crowdedServerList(document);
      if (list != null) {
        return ConfigFailure(
          ConfigFailureReason.invalidXrayParameter,
          detail: list,
        );
      }
    }
  }
  return null;
}

/// Told at import: the engine would fail the set at every connect.
ConfigFailure? _awgSettingRefused(Server server) {
  for (final container in server.containers) {
    final settings = switch (container.protocolConfig) {
      AwgProtocolConfig(:final client) ||
      WireGuardProtocolConfig(:final client) => client,
      _ => null,
    };
    if (settings == null) continue;
    for (final MapEntry(:key, :value) in validateAwgSettings(
      settings,
    ).entries) {
      if (value.refusedByEngine) {
        return ConfigFailure(
          ConfigFailureReason.invalidAwgParameter,
          detail: key,
        );
      }
    }
  }
  return null;
}

/// Empty for non-UTF-8, which then reads as `malformed`.
String _decodeUtf8(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return '';
  }
}
