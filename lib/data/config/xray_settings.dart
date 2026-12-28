import 'dart:convert';
import 'dart:io' show InternetAddress;
import 'dart:math';

import '../../core/text/punycode.dart';
import 'config_keys.dart';
import 'json_read.dart';

/// Server-side XRay keys. They stay a raw map so unmodelled third-party keys
/// survive export. Reads fall back to the defaults below.
abstract final class XraySettingKeys {
  static const String site = 'site';

  /// The owner's own site on the server stands behind REALITY. [site] and
  /// [sni] keep the borrowed one for the way back.
  static const String ownSite = 'xray_own_site';
  static const String ownSiteDomain = 'xray_own_site_domain';

  static const String security = 'xray_security';
  static const String flow = 'xray_flow';
  static const String fingerprint = 'xray_fingerprint';
  static const String sni = 'xray_sni';
  static const String alpn = 'xray_alpn';

  /// REALITY signs its certificate with ML-DSA-65 too. Clients without the
  /// key go on without checking it.
  static const String mldsa65 = 'xray_mldsa65';

  /// VLESS Encryption with ML-KEM-768 authentication. Clients issued before
  /// it was switched on stop connecting.
  static const String vlessEncryption = 'xray_vless_encryption';

  static const String transport = 'xray_transport';

  /// A MASQUE entrance beside the main one, over HTTP/3 on the same port.
  static const String masque = 'xray_masque';

  /// The UDP port MASQUE takes when the main entrance holds the UDP half of
  /// its own: published beside it, which rebuilds the container.
  static const String masquePort = 'xray_masque_port';

  /// An XDRIVE entrance: the flag, the storage both ends poll and the folder
  /// in it — a Drive folder id, or an object prefix in a bucket.
  static const String xdrive = 'xray_xdrive';
  static const String xdriveStorage = 'xray_xdrive_storage';
  static const String xdriveFolder = 'xray_xdrive_folder';

  /// The owner's OAuth client and the token Google granted it.
  static const String xdriveClientId = 'xray_xdrive_client_id';
  static const String xdriveClientSecret = 'xray_xdrive_client_secret';
  static const String xdriveRefreshToken = 'xray_xdrive_refresh_token';

  /// An S3-compatible bucket and the static key pair that signs for it.
  static const String xdriveS3Endpoint = 'xray_xdrive_s3_endpoint';
  static const String xdriveS3Region = 'xray_xdrive_s3_region';
  static const String xdriveS3Bucket = 'xray_xdrive_s3_bucket';
  static const String xdriveS3PathStyle = 'xray_xdrive_s3_path_style';
  static const String xdriveS3AccessKey = 'xray_xdrive_s3_access_key';
  static const String xdriveS3SecretKey = 'xray_xdrive_s3_secret_key';

  /// What an issued access must not carry in its server half: whatever opens
  /// the owner's storage.
  static const Set<String> xdriveSecrets = <String>{
    xdriveClientId,
    xdriveClientSecret,
    xdriveRefreshToken,
    xdriveS3AccessKey,
    xdriveS3SecretKey,
  };

  static const String xhttpMode = 'xhttp_mode';
  static const String xhttpHost = 'xhttp_host';
  static const String xhttpPath = 'xhttp_path';
  static const String xhttpUplinkMethod = 'xhttp_uplink_method';
  static const String xhttpDisableGrpc = 'xhttp_disable_grpc';
  static const String xhttpDisableSse = 'xhttp_disable_sse';
  static const String xhttpWideWindows = 'xhttp_wide_windows';
  static const String xhttpSessionPlacement = 'xhttp_session_placement';
  static const String xhttpSessionKey = 'xhttp_session_key';
  static const String xhttpSeqPlacement = 'xhttp_seq_placement';
  static const String xhttpSeqKey = 'xhttp_seq_key';
  static const String xhttpUplinkDataPlacement = 'xhttp_uplink_data_placement';
  static const String xhttpUplinkDataKey = 'xhttp_uplink_data_key';
  static const String xhttpUplinkChunkSize = 'xhttp_uplink_chunk_size';
  static const String xhttpScMaxBufferedPosts = 'xhttp_sc_max_buffered_posts';
  static const String xhttpScMaxEachPostBytesMin =
      'xhttp_sc_max_each_post_bytes_min';
  static const String xhttpScMaxEachPostBytesMax =
      'xhttp_sc_max_each_post_bytes_max';
  static const String xhttpScMinPostsIntervalMsMin =
      'xhttp_sc_min_posts_interval_ms_min';
  static const String xhttpScMinPostsIntervalMsMax =
      'xhttp_sc_min_posts_interval_ms_max';
  static const String xhttpScStreamUpServerSecsMin =
      'xhttp_sc_stream_up_server_secs_min';
  static const String xhttpScStreamUpServerSecsMax =
      'xhttp_sc_stream_up_server_secs_max';

  static const String mkcpTti = 'mkcp_tti';
  static const String mkcpUplinkCapacity = 'mkcp_uplink_capacity';
  static const String mkcpDownlinkCapacity = 'mkcp_downlink_capacity';
  static const String mkcpMtu = 'mkcp_mtu';
  static const String mkcpCwndMultiplier = 'mkcp_cwnd_multiplier';
  static const String mkcpMaxSendingWindow = 'mkcp_max_sending_window';

  static const String xPaddingBytesMin = 'xpadding_bytes_min';
  static const String xPaddingBytesMax = 'xpadding_bytes_max';
  static const String xPaddingObfsMode = 'xpadding_obfs_mode';
  static const String xPaddingKey = 'xpadding_key';
  static const String xPaddingHeader = 'xpadding_header';
  static const String xPaddingPlacement = 'xpadding_placement';
  static const String xPaddingMethod = 'xpadding_method';

  static const String xmuxEnabled = 'xmux_enabled';
  static const String xmuxMaxConcurrencyMin = 'xmux_max_concurrency_min';
  static const String xmuxMaxConcurrencyMax = 'xmux_max_concurrency_max';
  static const String xmuxMaxConnectionsMin = 'xmux_max_connections_min';
  static const String xmuxMaxConnectionsMax = 'xmux_max_connections_max';
  static const String xmuxCMaxReuseTimesMin = 'xmux_c_max_reuse_times_min';
  static const String xmuxCMaxReuseTimesMax = 'xmux_c_max_reuse_times_max';
  static const String xmuxHMaxRequestTimesMin = 'xmux_h_max_request_times_min';
  static const String xmuxHMaxRequestTimesMax = 'xmux_h_max_request_times_max';
  static const String xmuxHMaxReusableSecsMin = 'xmux_h_max_reusable_secs_min';
  static const String xmuxHMaxReusableSecsMax = 'xmux_h_max_reusable_secs_max';
  static const String xmuxHKeepAlivePeriod = 'xmux_h_keep_alive_period';

  /// XHTTP past the mode, host and path: where the session, the order and the
  /// uplink travel, and how posts are cut.
  static const List<String> xhttpFineTuning = <String>[
    xhttpSessionPlacement,
    xhttpSessionKey,
    xhttpSeqPlacement,
    xhttpSeqKey,
    xhttpUplinkDataPlacement,
    xhttpUplinkDataKey,
    xhttpUplinkChunkSize,
    xhttpScMaxBufferedPosts,
    xhttpScMaxEachPostBytesMin,
    xhttpScMaxEachPostBytesMax,
    xhttpScMinPostsIntervalMsMin,
    xhttpScMinPostsIntervalMsMax,
    xhttpScStreamUpServerSecsMin,
    xhttpScStreamUpServerSecsMax,
  ];

  static const List<String> xPaddingKeys = <String>[
    xPaddingObfsMode,
    xPaddingBytesMin,
    xPaddingBytesMax,
    xPaddingKey,
    xPaddingHeader,
    xPaddingPlacement,
    xPaddingMethod,
  ];

  static const List<String> xmuxKeys = <String>[
    xmuxEnabled,
    xmuxMaxConcurrencyMin,
    xmuxMaxConcurrencyMax,
    xmuxMaxConnectionsMin,
    xmuxMaxConnectionsMax,
    xmuxCMaxReuseTimesMin,
    xmuxCMaxReuseTimesMax,
    xmuxHMaxRequestTimesMin,
    xmuxHMaxRequestTimesMax,
    xmuxHMaxReusableSecsMin,
    xmuxHMaxReusableSecsMax,
    xmuxHKeepAlivePeriod,
  ];

  /// Read through [xrayFlag], not as text.
  static const Set<String> flags = <String>{
    ownSite,
    masque,
    xdrive,
    mldsa65,
    vlessEncryption,
    xhttpDisableGrpc,
    xhttpDisableSse,
    xhttpWideWindows,
    xPaddingObfsMode,
    xmuxEnabled,
  };
}

/// The original's `protocolConstants.h`, namespace `protocols::xray`.
abstract final class XrayDefaults {
  static const String port = '443';
  static const String site = 'www.googletagmanager.com';

  /// A new container takes one at random, so servers do not share one SNI.
  /// Each carries the ML-DSA-65 signature and agrees on X25519MLKEM768 and h2.
  /// [site] stays the original's, as a config without the key means it.
  static const List<String> installSites = <String>[
    'www.samsung.com',
    'www.nvidia.com',
    'www.mozilla.org',
    'www.amd.com',
    'www.hp.com',
    'www.oracle.com',
    'www.sony.com',
    'www.ibm.com',
  ];

  static const String localProxyPort = '10808';
  static const String localListenAddress = '127.0.0.1';

  static const String security = 'reality';
  static const String flow = 'xtls-rprx-vision';
  static const String flowUdp443 = 'xtls-rprx-vision-udp443';
  static const String transport = 'raw';
  static const String fingerprint = 'chrome';

  /// Only `Hello*_Auto` aliases: the others are pinned to aged browsers.
  static const List<String> fingerprints = [fingerprint, 'firefox', 'safari'];

  static const String alpn = 'h2';

  /// What `Auto` picks under REALITY, the original's default too.
  static const String xhttpMode = 'Stream-one';
  static const String xhttpUplinkMethod = 'POST';
  static const String xhttpSessionPlacement = 'Path';
  static const String xhttpSeqPlacement = 'Path';
  static const String xhttpUplinkDataPlacement = 'Body';
  static const String xhttpHost = site;
  static const String xhttpUplinkChunkSize = '0';
  static const String xhttpScMaxEachPostBytesMin = '1000000';
  static const String xhttpScMaxEachPostBytesMax = '1000000';
  static const String xhttpScMinPostsIntervalMsMin = '100';
  static const String xhttpScMinPostsIntervalMsMax = '800';
  static const String xhttpScStreamUpServerSecsMin = '1';
  static const String xhttpScStreamUpServerSecsMax = '100';

  static const String xPaddingPlacement = 'Cookie';
  static const String xPaddingMethod = 'Repeat-x';
  static const String xPaddingKey = 'x_padding';
  static const String xPaddingHeader = 'X-Padding';

  /// The core's own range: a server file without the field checks against it.
  static const String xPaddingBytesMin = '100';
  static const String xPaddingBytesMax = '1000';

  static const String mkcpTti = '50';
  static const String mkcpUplinkCapacity = '5';
  static const String mkcpDownlinkCapacity = '20';
  static const String mkcpMtu = '1350';
  static const String mkcpCwndMultiplier = '1';

  /// Must match the original's defaults, or configs edited here and there
  /// diverge.
  static const Map<String, String> byKey = <String, String>{
    XraySettingKeys.site: site,
    XraySettingKeys.security: security,
    XraySettingKeys.flow: flow,
    XraySettingKeys.fingerprint: fingerprint,
    XraySettingKeys.alpn: alpn,
    XraySettingKeys.transport: transport,
    XraySettingKeys.xhttpMode: xhttpMode,
    XraySettingKeys.xhttpHost: xhttpHost,
    XraySettingKeys.xhttpUplinkMethod: xhttpUplinkMethod,
    XraySettingKeys.xhttpSessionPlacement: xhttpSessionPlacement,
    XraySettingKeys.xhttpSeqPlacement: xhttpSeqPlacement,
    XraySettingKeys.xhttpUplinkDataPlacement: xhttpUplinkDataPlacement,
    XraySettingKeys.xhttpUplinkChunkSize: xhttpUplinkChunkSize,
    XraySettingKeys.xhttpScMaxEachPostBytesMin: xhttpScMaxEachPostBytesMin,
    XraySettingKeys.xhttpScMaxEachPostBytesMax: xhttpScMaxEachPostBytesMax,
    XraySettingKeys.xhttpScMinPostsIntervalMsMin: xhttpScMinPostsIntervalMsMin,
    XraySettingKeys.xhttpScMinPostsIntervalMsMax: xhttpScMinPostsIntervalMsMax,
    XraySettingKeys.xhttpScStreamUpServerSecsMin: xhttpScStreamUpServerSecsMin,
    XraySettingKeys.xhttpScStreamUpServerSecsMax: xhttpScStreamUpServerSecsMax,
    XraySettingKeys.xPaddingPlacement: xPaddingPlacement,
    XraySettingKeys.xPaddingMethod: xPaddingMethod,
    XraySettingKeys.xPaddingKey: xPaddingKey,
    XraySettingKeys.xPaddingHeader: xPaddingHeader,
    XraySettingKeys.xPaddingBytesMin: xPaddingBytesMin,
    XraySettingKeys.xPaddingBytesMax: xPaddingBytesMax,
    XraySettingKeys.mkcpTti: mkcpTti,
    XraySettingKeys.mkcpUplinkCapacity: mkcpUplinkCapacity,
    XraySettingKeys.mkcpDownlinkCapacity: mkcpDownlinkCapacity,
    XraySettingKeys.mkcpMtu: mkcpMtu,
    XraySettingKeys.mkcpCwndMultiplier: mkcpCwndMultiplier,
    ConfigKeys.port: port,
  };

  /// On by default, as the original initialises them.
  static const Set<String> flagsOnByDefault = <String>{
    XraySettingKeys.xhttpDisableGrpc,
    XraySettingKeys.xhttpDisableSse,
    XraySettingKeys.xPaddingObfsMode,
    XraySettingKeys.xmuxEnabled,
  };
}

/// Falls back to what the original would use.
String xraySetting(Map<String, Object?> server, String key) =>
    readString(server, key) ?? XrayDefaults.byKey[key] ?? '';

bool xrayFlag(Map<String, Object?> server, String key) {
  final value = server[key];
  return switch (value) {
    final bool flag => flag,
    'true' || '1' || 'on' => true,
    'false' || '0' || 'off' => false,
    _ => XrayDefaults.flagsOnByDefault.contains(key),
  };
}

/// Anything unknown reads as the default.
String xrayTransportOf(Map<String, Object?> server) {
  final transport = xraySetting(server, XraySettingKeys.transport);
  return const {'raw', 'xhttp', 'mkcp'}.contains(transport)
      ? transport
      : XrayDefaults.transport;
}

/// mKCP and XHTTP over HTTP/3 take the UDP half of the port.
bool xrayMainTakesUdp(Map<String, Object?> server) =>
    switch (xrayTransportOf(server)) {
      'mkcp' => true,
      'xhttp' => xraySetting(server, XraySettingKeys.alpn).contains('h3'),
      _ => false,
    };

const String _defaultMasquePort = '8443';

int xrayMainPortOf(Map<String, Object?> server) =>
    int.tryParse(xraySetting(server, ConfigKeys.port)) ??
    int.parse(XrayDefaults.port);

/// The UDP half of the main port where it is free, a port of its own where
/// the main entrance holds it.
int xrayMasquePortOf(Map<String, Object?> server) {
  final main = xrayMainPortOf(server);
  if (!xrayMainTakesUdp(server)) return main;
  return int.tryParse(
        readString(server, XraySettingKeys.masquePort) ?? _defaultMasquePort,
      ) ??
      int.parse(_defaultMasquePort);
}

/// The UDP ports the container publishes. Nothing but MASQUE and a main
/// entrance over UDP listens there, and an idle `443/udp` would keep
/// AmneziaWG off its default port.
Set<int> xrayUdpPublished(Map<String, Object?> server) => {
  if (xrayMainTakesUdp(server) || xrayMasqueOn(server)) xrayMainPortOf(server),
  if (xrayMasqueOn(server)) xrayMasquePortOf(server),
};

/// Beside a main entrance over UDP, MASQUE needs a port of its own that is
/// not the main one.
bool xrayMasqueOn(Map<String, Object?> server) {
  if (!xrayFlag(server, XraySettingKeys.masque)) return false;
  if (!xrayMainTakesUdp(server)) return true;
  final own = xrayMasquePortOf(server);
  return own > 0 && own < 65536 && own != xrayMainPortOf(server);
}

/// What opens the storage of an XDRIVE entrance, and the folder in it.
sealed class XrayXdriveGrant {
  const XrayXdriveGrant({required this.folder});

  final String folder;
}

final class XrayGoogleDriveGrant extends XrayXdriveGrant {
  const XrayGoogleDriveGrant({
    required this.clientId,
    required this.clientSecret,
    required this.refreshToken,
    required super.folder,
  });

  final String clientId;
  final String clientSecret;
  final String refreshToken;
}

final class XrayS3Grant extends XrayXdriveGrant {
  const XrayS3Grant({
    required this.endpoint,
    required this.region,
    required this.bucket,
    required this.pathStyle,
    required this.accessKey,
    required this.secretKey,
    required super.folder,
  });

  final String endpoint;

  /// Empty leaves the core its default.
  final String region;
  final String bucket;
  final bool pathStyle;
  final String accessKey;
  final String secretKey;
}

abstract final class XrayXdriveStorages {
  static const String googleDrive = 'google-drive';
  static const String s3 = 's3';
}

/// Null until the storage has been granted. Settings without
/// [XraySettingKeys.xdriveStorage] are Google's, as every grant was before S3.
XrayXdriveGrant? xrayXdriveGrant(Map<String, Object?> server) {
  String? read(String key) => readString(server, key);
  final folder = read(XraySettingKeys.xdriveFolder);
  if (folder == null) return null;
  return switch (read(XraySettingKeys.xdriveStorage)) {
    XrayXdriveStorages.s3 => switch ((
      read(XraySettingKeys.xdriveS3Endpoint),
      read(XraySettingKeys.xdriveS3Bucket),
      read(XraySettingKeys.xdriveS3AccessKey),
      read(XraySettingKeys.xdriveS3SecretKey),
    )) {
      (
        final String endpoint,
        final String bucket,
        final String accessKey,
        final String secretKey,
      ) =>
        XrayS3Grant(
          endpoint: endpoint,
          region: read(XraySettingKeys.xdriveS3Region) ?? '',
          bucket: bucket,
          pathStyle: server[XraySettingKeys.xdriveS3PathStyle] != false,
          accessKey: accessKey,
          secretKey: secretKey,
          folder: folder,
        ),
      _ => null,
    },
    XrayXdriveStorages.googleDrive || null => switch ((
      read(XraySettingKeys.xdriveClientId),
      read(XraySettingKeys.xdriveClientSecret),
      read(XraySettingKeys.xdriveRefreshToken),
    )) {
      (
        final String clientId,
        final String clientSecret,
        final String refreshToken,
      ) =>
        XrayGoogleDriveGrant(
          clientId: clientId,
          clientSecret: clientSecret,
          refreshToken: refreshToken,
          folder: folder,
        ),
      _ => null,
    },
    _ => null,
  };
}

/// The settings that record [grant], the other storage's keys cleared so a
/// change of storage leaves nothing of the old one behind.
Map<String, Object?> xrayXdriveGrantSettings(XrayXdriveGrant grant) =>
    <String, Object?>{
      for (final key in _xdriveStorageKeys) key: null,
      XraySettingKeys.xdriveFolder: grant.folder,
      ...switch (grant) {
        XrayGoogleDriveGrant() => <String, Object?>{
          XraySettingKeys.xdriveStorage: XrayXdriveStorages.googleDrive,
          XraySettingKeys.xdriveClientId: grant.clientId,
          XraySettingKeys.xdriveClientSecret: grant.clientSecret,
          XraySettingKeys.xdriveRefreshToken: grant.refreshToken,
        },
        XrayS3Grant() => <String, Object?>{
          XraySettingKeys.xdriveStorage: XrayXdriveStorages.s3,
          XraySettingKeys.xdriveS3Endpoint: grant.endpoint,
          XraySettingKeys.xdriveS3Region: grant.region,
          XraySettingKeys.xdriveS3Bucket: grant.bucket,
          XraySettingKeys.xdriveS3PathStyle: grant.pathStyle,
          XraySettingKeys.xdriveS3AccessKey: grant.accessKey,
          XraySettingKeys.xdriveS3SecretKey: grant.secretKey,
        },
      },
    };

/// What `ValidateS3Config` of the core refuses at load, and plain HTTP besides:
/// the exchange would cross the network readable.
enum XrayS3Problem { endpoint, region, bucket, accessKey, secretKey }

Set<XrayS3Problem> xrayS3Problems({
  required String endpoint,
  required String region,
  required String bucket,
  required bool pathStyle,
  required String accessKey,
  required String secretKey,
}) {
  final uri = Uri.tryParse(endpoint);
  final host = uri?.host ?? '';
  final endpointOk =
      uri != null &&
      uri.scheme == 'https' &&
      host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment;
  final virtualHosted = !pathStyle;
  final bucketOk =
      bucket.isNotEmpty &&
      !bucket.contains('/') &&
      !_controls.hasMatch(bucket) &&
      (!virtualHosted ||
          (_dnsBucket.hasMatch(bucket) &&
              !bucket.contains('..') &&
              InternetAddress.tryParse(host) == null));
  return {
    if (!endpointOk) XrayS3Problem.endpoint,
    if (region.contains(RegExp(r'[/,\s]')) || _controls.hasMatch(region))
      XrayS3Problem.region,
    if (!bucketOk) XrayS3Problem.bucket,
    if (accessKey.isEmpty ||
        accessKey.contains(RegExp(r'[/,\s]')) ||
        _controls.hasMatch(accessKey))
      XrayS3Problem.accessKey,
    if (secretKey.isEmpty || _controls.hasMatch(secretKey))
      XrayS3Problem.secretKey,
  };
}

final RegExp _controls = RegExp(r'[\x00-\x1f\x7f]');
final RegExp _dnsBucket = RegExp(r'^[a-z0-9-]+(?:\.[a-z0-9-]+)*$');

const List<String> _xdriveStorageKeys = <String>[
  XraySettingKeys.xdriveClientId,
  XraySettingKeys.xdriveClientSecret,
  XraySettingKeys.xdriveRefreshToken,
  XraySettingKeys.xdriveS3Endpoint,
  XraySettingKeys.xdriveS3Region,
  XraySettingKeys.xdriveS3Bucket,
  XraySettingKeys.xdriveS3PathStyle,
  XraySettingKeys.xdriveS3AccessKey,
  XraySettingKeys.xdriveS3SecretKey,
];

bool xrayXdriveOn(Map<String, Object?> server) =>
    xrayFlag(server, XraySettingKeys.xdrive) && xrayXdriveGrant(server) != null;

/// mKCP with REALITY becomes `none`, as in the original. The server must be
/// built the same way or the handshakes disagree.
String xraySecurityOf(Map<String, Object?> server) {
  final security = xraySetting(server, XraySettingKeys.security);
  if (xrayTransportOf(server) == 'mkcp' && security == 'reality') return 'none';
  return security;
}

/// An empty flow is the original's «no flow», not a cleared field.
String xrayFlowSetting(Map<String, Object?> server) =>
    switch (server[XraySettingKeys.flow]) {
      final String flow => flow,
      _ => XrayDefaults.flow,
    };

/// Whether [a] and [b] configure the server alike: a key written with the
/// value its absence already means is no change.
bool xraySettingsAlike(Map<String, Object?> a, Map<String, Object?> b) => {
  ...a.keys,
  ...b.keys,
}.every((key) => _effective(a, key) == _effective(b, key));

Object? _effective(Map<String, Object?> server, String key) {
  if (XraySettingKeys.flags.contains(key)) return xrayFlag(server, key);
  if (key == XraySettingKeys.flow) return xrayFlowSetting(server);
  return switch (server[key]) {
    null || String() || num() || bool() => xraySetting(server, key),
    final other => jsonEncode(other),
  };
}

/// Whether writing [value] under [key] drops the key back to its default.
bool isClearedSetting(String key, Object? value) =>
    value == null ||
    (value is String && value.isEmpty && key != XraySettingKeys.flow);

/// Only a raw transport under TLS or REALITY carries a flow.
String xrayFlowOf(Map<String, Object?> server) {
  final transport = xrayTransportOf(server);
  final security = xraySecurityOf(server);
  final secure = security == 'tls' || security == 'reality';
  if (transport != 'raw' || !secure) return '';
  return xrayFlowSetting(server);
}

/// The UDP/443 variant exists only in an outbound, an inbound refuses to load
/// with it, so the server entry carries plain Vision.
String xrayServerFlow(String flow) =>
    flow == XrayDefaults.flowUdp443 ? XrayDefaults.flow : flow;

/// What a client sends to a server entry carrying [serverFlow]: an access
/// issued under an earlier flow keeps that flow, or the core turns it away.
String xrayClientFlow(Map<String, Object?> server, String serverFlow) {
  final flow = xrayFlowOf(server);
  return xrayServerFlow(flow) == serverFlow ? flow : serverFlow;
}

enum XraySide { server, client }

/// Shared by both sides so they cannot drift. Knobs only a client reads stay
/// out of the server's file.
Map<String, Object?> buildXrayStreamSettings(
  Map<String, Object?> server, {
  required XraySide side,
}) {
  final transport = xrayTransportOf(server);
  final security = xraySecurityOf(server);
  final client = side == XraySide.client;

  final stream = <String, Object?>{
    'network': switch (transport) {
      'xhttp' => 'xhttp',
      'mkcp' => 'kcp',
      _ => 'tcp',
    },
    'security': security,
  };

  if (security == 'tls') {
    final alpn = <String>[
      for (final entry in xraySetting(server, XraySettingKeys.alpn).split(','))
        if (entry.trim().isNotEmpty) _alpnName(entry.trim()),
    ];
    stream['tlsSettings'] = <String, Object?>{
      'serverName': _sniOf(server),
      if (alpn.isNotEmpty) 'alpn': alpn,
      if (client)
        'fingerprint': xraySetting(server, XraySettingKeys.fingerprint),
    };
  }

  if (transport == 'xhttp') {
    stream['xhttpSettings'] = _xhttpSettings(server, client: client);
  }
  if (transport == 'mkcp') stream['kcpSettings'] = _mkcpSettings(server);

  return stream;
}

String _sniOf(Map<String, Object?> server) =>
    xrayOwnSiteOf(server) ?? _borrowedNameOf(server);

String _borrowedNameOf(Map<String, Object?> server) {
  final sni = xraySetting(server, XraySettingKeys.sni);
  return sni.isEmpty ? xraySetting(server, XraySettingKeys.site) : sni;
}

/// Where the owner's site listens beside the core. Nothing else may take it.
const String xrayOwnSiteTarget = '127.0.0.1:8443';

/// The certificate authority looks for the site there and nowhere else.
const String _certificatePort = '443';

/// What a certificate is issued for: a name of the public DNS.
final RegExp _certifiableName = RegExp(
  r'^(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9]$',
);

enum XrayOwnSiteProblem { domain, port }

/// Why the owner's site cannot stand behind REALITY as set. Null when it can,
/// or is not asked for.
XrayOwnSiteProblem? xrayOwnSiteProblem(Map<String, Object?> server) {
  if (!_wantsOwnSite(server)) return null;
  if (_ownDomain(server) == null) return XrayOwnSiteProblem.domain;
  return xraySetting(server, ConfigKeys.port) == _certificatePort
      ? null
      : XrayOwnSiteProblem.port;
}

/// The owner's domain, as it travels the wire, when its site on the server
/// itself stands behind REALITY in place of somebody else's.
String? xrayOwnSiteOf(Map<String, Object?> server) =>
    _wantsOwnSite(server) && xrayOwnSiteProblem(server) == null
    ? _ownDomain(server)
    : null;

bool _wantsOwnSite(Map<String, Object?> server) =>
    xraySecurityOf(server) == 'reality' &&
    xrayFlag(server, XraySettingKeys.ownSite);

String? _ownDomain(Map<String, Object?> server) {
  final name = toAsciiDomain(
    xraySetting(server, XraySettingKeys.ownSiteDomain),
  );
  return name != null && _certifiableName.hasMatch(name) ? name : null;
}

/// The field holding the name REALITY is greeted with, when that name is an
/// address: a client sends no SNI for one, and REALITY hands it the mask site.
String? xrayRealityAddressField(Map<String, Object?> server) {
  if (xraySecurityOf(server) != 'reality') return null;
  if (InternetAddress.tryParse(_sniOf(server)) == null) return null;
  return xraySetting(server, XraySettingKeys.sni).isEmpty
      ? XraySettingKeys.site
      : XraySettingKeys.sni;
}

/// Whether REALITY answers to one name and forwards to another: a prober with
/// the certificate's name then lands on a different site. Legitimate only when
/// the site really serves that name.
bool xraySiteAndSniDiffer(Map<String, Object?> server) {
  if (xraySecurityOf(server) != 'reality' || _wantsOwnSite(server)) {
    return false;
  }
  final sni = xraySetting(server, XraySettingKeys.sni);
  return sni.isNotEmpty && sni != xraySetting(server, XraySettingKeys.site);
}

Map<String, Object?> xrayClientReality(
  Map<String, Object?> server, {
  required String publicKey,
  required String shortId,
  String? mldsa65Verify,
}) => <String, Object?>{
  'fingerprint': xraySetting(server, XraySettingKeys.fingerprint),
  'serverName': _sniOf(server),
  'publicKey': publicKey,
  'shortId': shortId,
  'spiderX': '',
  'mldsa65Verify': ?mldsa65Verify,
};

Map<String, Object?> xrayServerReality(
  Map<String, Object?> server, {
  required String privateKey,
  required String shortId,
  String? mldsa65Seed,
  List<String> earlierNames = const <String>[],
}) {
  final own = xrayOwnSiteOf(server);
  final site = xraySetting(server, XraySettingKeys.site);
  return <String, Object?>{
    'dest': own == null ? '$site:443' : xrayOwnSiteTarget,
    'privateKey': privateKey,
    // The owner's site answers to any name, so issued keys keep theirs.
    'serverNames': own == null
        ? <String>[_borrowedNameOf(server)]
        : <String>{own, _borrowedNameOf(server), ...earlierNames}.toList(),
    'shortIds': <String>[shortId],
    'mldsa65Seed': ?mldsa65Seed,
  };
}

/// ML-DSA-65 exists only for REALITY: TLS has a real certificate chain.
bool xrayWantsMldsa65(Map<String, Object?> server) =>
    xraySecurityOf(server) == 'reality' &&
    xrayFlag(server, XraySettingKeys.mldsa65);

bool xrayWantsVlessEncryption(Map<String, Object?> server) =>
    xrayFlag(server, XraySettingKeys.vlessEncryption);

/// The uplink method only a core of v26.10.31 or newer serves.
bool xrayUplinkIsOptions(Map<String, Object?> server) =>
    xraySetting(server, XraySettingKeys.transport) == 'xhttp' &&
    xraySetting(server, XraySettingKeys.xhttpUplinkMethod).toUpperCase() ==
        'OPTIONS';

/// The receive windows of the server's HTTP/2, 1 MiB in Go by default, cap the
/// uplink of a whole connection at about a window per round trip (#7282).
const Map<String, Object?> _wideH2Windows = <String, Object?>{
  'MaxReceiveBufferPerConnection': 10 << 20,
  'MaxReceiveBufferPerStream': 10 << 20,
};

Map<String, Object?> _xhttpSettings(
  Map<String, Object?> server, {
  required bool client,
}) {
  final mode = _xhttpMode(xraySetting(server, XraySettingKeys.xhttpMode));
  final packetUp = mode == 'packet-up';
  final method = xraySetting(
    server,
    XraySettingKeys.xhttpUplinkMethod,
  ).toUpperCase();
  final settings = <String, Object?>{
    'host': xraySetting(server, XraySettingKeys.xhttpHost),
    'mode': mode,
    // The core takes GET only for packet-up and refuses to load otherwise.
    if (client)
      'uplinkHTTPMethod': method == 'GET' && !packetUp
          ? XrayDefaults.xhttpUplinkMethod
          : method,
    'noGRPCHeader': xrayFlag(server, XraySettingKeys.xhttpDisableGrpc),
    'noSSEHeader': xrayFlag(server, XraySettingKeys.xhttpDisableSse),
    if (!client && xrayFlag(server, XraySettingKeys.xhttpWideWindows))
      'h2Params': _wideH2Windows,
  };

  _write(settings, 'path', xraySetting(server, XraySettingKeys.xhttpPath));

  final session = _placement(
    xraySetting(server, XraySettingKeys.xhttpSessionPlacement),
  );
  _write(settings, 'sessionIDPlacement', session);
  _write(
    settings,
    'sessionIDKey',
    xraySetting(server, XraySettingKeys.xhttpSessionKey),
  );
  _write(
    settings,
    'seqPlacement',
    _placement(xraySetting(server, XraySettingKeys.xhttpSeqPlacement)),
  );
  _write(settings, 'seqKey', xraySetting(server, XraySettingKeys.xhttpSeqKey));

  final uplink = _uplinkPlacement(
    xraySetting(server, XraySettingKeys.xhttpUplinkDataPlacement),
  );
  // The core refuses header and cookie outside packet-up.
  if (packetUp || (uplink != 'header' && uplink != 'cookie')) {
    settings['uplinkDataPlacement'] = uplink;
  }
  _write(
    settings,
    'uplinkDataKey',
    xraySetting(server, XraySettingKeys.xhttpUplinkDataKey),
  );

  final chunk = xraySetting(server, XraySettingKeys.xhttpUplinkChunkSize);
  final chunkSize = int.tryParse(chunk);
  if (client && chunkSize != null && chunkSize != 0) {
    settings['uplinkChunkSize'] = chunkSize;
  }

  final buffered = int.tryParse(
    xraySetting(server, XraySettingKeys.xhttpScMaxBufferedPosts),
  );
  if (buffered != null) settings['scMaxBufferedPosts'] = buffered;

  // A zero upper bound is the core's default. A zero start under a set one panics a packet-up dial.
  _range(
    settings,
    'scMaxEachPostBytes',
    xraySetting(server, XraySettingKeys.xhttpScMaxEachPostBytesMin),
    xraySetting(server, XraySettingKeys.xhttpScMaxEachPostBytesMax),
    positiveStart: true,
  );
  if (client) {
    _range(
      settings,
      'scMinPostsIntervalMs',
      xraySetting(server, XraySettingKeys.xhttpScMinPostsIntervalMsMin),
      xraySetting(server, XraySettingKeys.xhttpScMinPostsIntervalMsMax),
    );
  }
  _range(
    settings,
    'scStreamUpServerSecs',
    xraySetting(server, XraySettingKeys.xhttpScStreamUpServerSecsMin),
    xraySetting(server, XraySettingKeys.xhttpScStreamUpServerSecsMax),
    positiveStart: true,
  );

  settings['xPaddingObfsMode'] = xrayFlag(
    server,
    XraySettingKeys.xPaddingObfsMode,
  );
  if (settings['xPaddingObfsMode'] == true) {
    _range(
      settings,
      'xPaddingBytes',
      xraySetting(server, XraySettingKeys.xPaddingBytesMin),
      xraySetting(server, XraySettingKeys.xPaddingBytesMax),
      // Zero is how the core reads «off», and it refuses that here.
      atLeast: 1,
    );
    settings['xPaddingKey'] = xraySetting(server, XraySettingKeys.xPaddingKey);
    settings['xPaddingHeader'] = xraySetting(
      server,
      XraySettingKeys.xPaddingHeader,
    );
    settings['xPaddingPlacement'] = _paddingPlacement(
      xraySetting(server, XraySettingKeys.xPaddingPlacement),
    );
    settings['xPaddingMethod'] = _paddingMethod(
      xraySetting(server, XraySettingKeys.xPaddingMethod),
    );
  }

  if (client && xrayFlag(server, XraySettingKeys.xmuxEnabled)) {
    final mux = <String, Object?>{};
    if (!xrayXmuxConflict(server)) {
      _muxRange(
        mux,
        'maxConcurrency',
        server,
        XraySettingKeys.xmuxMaxConcurrencyMin,
        XraySettingKeys.xmuxMaxConcurrencyMax,
      );
    }
    _muxRange(
      mux,
      'maxConnections',
      server,
      XraySettingKeys.xmuxMaxConnectionsMin,
      XraySettingKeys.xmuxMaxConnectionsMax,
    );
    _muxRange(
      mux,
      'cMaxReuseTimes',
      server,
      XraySettingKeys.xmuxCMaxReuseTimesMin,
      XraySettingKeys.xmuxCMaxReuseTimesMax,
    );
    _muxRange(
      mux,
      'hMaxRequestTimes',
      server,
      XraySettingKeys.xmuxHMaxRequestTimesMin,
      XraySettingKeys.xmuxHMaxRequestTimesMax,
    );
    _muxRange(
      mux,
      'hMaxReusableSecs',
      server,
      XraySettingKeys.xmuxHMaxReusableSecsMin,
      XraySettingKeys.xmuxHMaxReusableSecsMax,
    );
    final keepAlive = int.tryParse(
      xraySetting(server, XraySettingKeys.xmuxHKeepAlivePeriod),
    );
    if (keepAlive != null) mux['hKeepAlivePeriod'] = keepAlive;
    if (mux.isNotEmpty) settings['xmux'] = mux;
  }

  return settings;
}

/// The core refuses a client that limits xmux both ways, so maxConnections wins.
bool xrayXmuxConflict(Map<String, Object?> server) {
  bool set(String key) => (int.tryParse(xraySetting(server, key)) ?? 0) > 0;
  return (set(XraySettingKeys.xmuxMaxConcurrencyMin) ||
          set(XraySettingKeys.xmuxMaxConcurrencyMax)) &&
      (set(XraySettingKeys.xmuxMaxConnectionsMin) ||
          set(XraySettingKeys.xmuxMaxConnectionsMax));
}

/// Clamped to what the core loads: a value it refuses would keep the server
/// from starting.
Map<String, Object?> _mkcpSettings(Map<String, Object?> server) {
  final mtu = _int(server, XraySettingKeys.mkcpMtu).clamp(576, 1460);
  final window = int.tryParse(
    xraySetting(server, XraySettingKeys.mkcpMaxSendingWindow),
  );
  return <String, Object?>{
    'mtu': mtu,
    'tti': _int(server, XraySettingKeys.mkcpTti).clamp(10, 1000),
    'uplinkCapacity': _int(server, XraySettingKeys.mkcpUplinkCapacity),
    'downlinkCapacity': _int(server, XraySettingKeys.mkcpDownlinkCapacity),
    'cwndMultiplier': max(1, _int(server, XraySettingKeys.mkcpCwndMultiplier)),
    if (window != null && window >= mtu) 'maxSendingWindow': window,
  };
}

int _int(Map<String, Object?> server, String key) =>
    int.tryParse(xraySetting(server, key)) ??
    int.parse(XrayDefaults.byKey[key]!);

/// xray takes a range as the string `"from-to"`. Empty and `0-0` are refused by
/// the core, so they are not written.
void _range(
  Map<String, Object?> settings,
  String key,
  String from,
  String to, {
  int? atLeast,
  bool positiveStart = false,
}) {
  if (from.isEmpty && to.isEmpty) return;
  var start = int.tryParse(from.isEmpty ? to : from);
  var end = int.tryParse(to.isEmpty ? from : to);
  if (start == null || end == null) return;
  if (atLeast != null) {
    start = max(start, atLeast);
    end = max(end, atLeast);
  }
  if (positiveStart && end > 0) start = max(start, 1);
  if (end < start) end = start;
  settings[key] = '$start-$end';
}

void _muxRange(
  Map<String, Object?> mux,
  String key,
  Map<String, Object?> server,
  String minKey,
  String maxKey,
) {
  bool zero(String value) => value.isEmpty || value == '0';

  final from = xraySetting(server, minKey);
  final to = xraySetting(server, maxKey);
  if (zero(from) && zero(to)) return;
  mux[key] = '${from.isEmpty ? '0' : from}-${to.isEmpty ? '0' : to}';
}

void _write(Map<String, Object?> settings, String key, String value) {
  if (value.isNotEmpty) settings[key] = value;
}

String _xhttpMode(String mode) => switch (mode.trim().toLowerCase()) {
  '' => 'auto',
  final normalized => normalized,
};

String _placement(String value) {
  final normalized = value.trim();
  if (normalized.isEmpty || normalized.toLowerCase() == 'none') return '';
  return normalized.toLowerCase();
}

String _uplinkPlacement(String value) => switch (value.trim().toLowerCase()) {
  '' || 'body' => 'body',
  'auto' => 'auto',
  // No query placement for the uplink, the original substitutes header.
  'query' => 'header',
  final other => other,
};

String _paddingPlacement(String value) {
  final normalized = value.trim().toLowerCase();
  return switch (normalized) {
    '' => XrayDefaults.xPaddingPlacement.toLowerCase(),
    'body' || 'queryinheader' || 'query in header' => 'queryInHeader',
    _ => normalized,
  };
}

String _paddingMethod(String value) => switch (value.trim().toLowerCase()) {
  '' || 'repeat-x' || 'random' || 'zero' => 'repeat-x',
  'tokenish' => 'tokenish',
  final other => other,
};

String _alpnName(String value) => switch (value.toLowerCase()) {
  'http/2' => 'h2',
  'http/1.1' => 'http/1.1',
  _ => value,
};
