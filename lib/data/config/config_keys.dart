/// Verbatim from the original's `configKeys.h`. A drifted key makes its exports
/// unreadable.
abstract final class ConfigKeys {
  static const String hostName = 'hostName';
  static const String userName = 'userName';
  static const String password = 'password';
  static const String cert = 'cert';
  static const String port = 'port';

  /// The relay in front of the server, which clients dial instead of it.
  static const String cascadeEndpoint = 'cascade_endpoint';
  static const String cascadePort = 'cascade_port';
  static const String description = 'description';

  /// Not in the original: the desktop service hands them back in its status, so
  /// a window tells its own session from one raised past it.
  static const String sessionServerId = 'sessionServerId';

  /// Beside an XRay document: the tags of the outbounds its tunnel goes by, which
  /// say whether the session is alive.
  static const String tunnelOutbounds = 'tunnelOutbounds';

  /// The server's country for the home screen widget's flag.
  static const String sessionCountry = 'sessionCountry';
  static const String sessionContainer = 'sessionContainer';
  static const String sessionConfigDigest = 'sessionConfigDigest';

  /// The stored form of the way in a fallback raised, absent for the chosen
  /// one. The desktop service is not told: an unknown key costs it a live edit.
  static const String sessionVariant = 'sessionVariant';

  /// What the session was fixed with at its start, handed back in the status:
  /// a window opened over it builds the same config. Outside the digest.
  static const String sessionTerms = 'sessionTerms';
  static const String config = 'config';
  static const String configVersion = 'config_version';
  static const String formatVersion = 'format_version';

  /// Not in the original, which always reconnects.
  static const String reconnectOnNetworkChange = 'reconnectOnNetworkChange';
  static const String waitForNetwork = 'waitForNetwork';

  /// In the config because the Android service must honour it after a
  /// system-initiated restart, when nobody is there to resend it.
  static const String trustedNetworks = 'trustedNetworks';

  /// `[{transport, network?, container?, config}]`: whole configs the service
  /// raises by itself where the device stands, the session's own everywhere
  /// else. The container is named only where the rule names one.
  static const String networkServers = 'networkServers';

  /// `{sessionServerId, config}`: the session a network's rule moved away from,
  /// which every network without one returns to.
  static const String networkBase = 'networkBase';

  /// `{network, containers}`, see [encodePassedWays].
  static const String passedWays = 'passedWays';

  /// `[{config}]`: whole configs the Android service steps through when the
  /// notification's «Change server» is pressed, the next one first.
  static const String serverCircle = 'serverCircle';

  /// `{config, through}`: the next way into the same server, which the Android
  /// service takes once when this one goes silent, and the id of the server it
  /// enters by. Never kept in the window's copy of the running config.
  static const String spareVariant = 'spareVariant';

  /// The first hop of a WireGuard-family chain the client builds: the entry
  /// server's protocol, its data and its host.
  static const String clientEntry = 'clientEntry';

  /// An object of `from`, `to`, `minPeriod`, `maxPeriod` and `settleFor`, the
  /// last three in seconds. Carries no address: the engine reports the one it
  /// settled on.
  static const String portHopping = 'portHopping';

  static const String trafficCover = 'trafficCover';

  /// An object of `address` and `port`. Absent where the server runs no
  /// post-quantum peer, which tells the native sides not to ask.
  static const String pqPsk = 'pqPsk';

  /// `off`, `handover` or `always`. Whether a second link can exist is fixed at
  /// raise time, only that half belongs to `RunningTunnelConfig.comparable`.
  static const String dualPath = 'dualPath';

  /// `block`, `bypass` or `tunnel`, for XRay alone: a WireGuard config carries
  /// the choice in its own addresses. Absent reads as `block`.
  static const String ipv6Mode = 'ipv6Mode';

  static const String quietNotification = 'quietNotification';
  static const String anonymousNotification = 'anonymousNotification';
  static const String hiddenOnLockScreen = 'hiddenOnLockScreen';

  /// Android only, read by the service and never by an engine: a running
  /// session takes a change at once.
  static const String notificationParts = 'notificationParts';

  /// `{latitude, longitude}` the Android service feeds to the location
  /// providers while the session is up. Absent overrides nothing.
  static const String locationOverride = 'locationOverride';
  static const String latitude = 'latitude';
  static const String longitude = 'longitude';

  /// Absent for an interface session, which is how the native sides tell the
  /// two kinds apart.
  static const String proxy = 'proxy';
  static const String lastConfig = 'last_config';
  static const String containers = 'containers';
  static const String container = 'container';
  static const String defaultContainer = 'defaultContainer';
  static const String protocol = 'protocol';
  static const String transportProto = 'transport_proto';
  static const String isThirdPartyConfig = 'isThirdPartyConfig';

  /// Needed because a native WireGuard config the client obfuscated keeps
  /// `protocol: wireguard`.
  static const String isObfuscationEnabled = 'isObfuscationEnabled';

  static const String dns1 = 'dns1';
  static const String dns2 = 'dns2';

  /// Resolvers the session keeps reachable through the tunnel to ask whether
  /// they are there, and never forwards names to.
  static const String probedResolvers = 'probedResolvers';

  /// `plain`, `tls`, `https` or `quic`. Written everywhere though only the
  /// desktop service reads it, so configs do not differ per platform.
  static const String dnsTransport = 'dnsTransport';

  /// Encrypted resolvers for the server's own name, before the engines' own.
  static const String serverResolvers = 'serverResolvers';

  /// The address of the server's name that answered the client's probe, or the
  /// only one it has. The start it is sent with dials it, anything raised later
  /// looks the name up again.
  static const String answeringAddress = 'answeringAddress';

  /// Zones the server catches only in plain DNS through the tunnel. The app's
  /// resolver asks them so at [dns1] and [dns2] whatever the transport.
  static const String plainDnsNames = 'plainDnsNames';
  static const String systemDns = 'systemDns';

  /// `[{name, ipv4?, ipv6?}]`, the names the session's resolver answers itself.
  static const String dnsRecords = 'dnsRecords';

  static const String clientPrivKey = 'client_priv_key';
  static const String clientPubKey = 'client_pub_key';
  static const String serverPubKey = 'server_pub_key';
  static const String pskKey = 'psk_key';
  static const String mtu = 'mtu';
  static const String allowedIps = 'allowed_ips';
  static const String persistentKeepAlive = 'persistent_keep_alive';
  static const String clientIp = 'client_ip';
  static const String clientId = 'clientId';

  /// The XRay container's second entrance, beside [config]: a whole document.
  static const String masqueConfig = 'masque_config';

  /// The XRay container's XDRIVE entrance, beside [config].
  static const String xdriveConfig = 'xdrive_config';

  /// The entrance this device connects through first, by its name.
  static const String firstEntrance = 'first_entrance';
  static const String localPort = 'local_port';

  /// Read, never written: older builds of this port stored the key without the
  /// original's underscore.
  static const String legacyLocalPort = 'localPort';
  static const String subnetAddress = 'subnet_address';
  static const String subnetMask = 'subnet_mask';
  static const String subnetCidr = 'subnet_cidr';
  static const String protocolVersion = 'protocol_version';

  /// DefaultVPN's spelling, which introduced the feature to the shared format.
  static const String sendPayload = 'send_payload';
  static const String knockEndpoint = 'endpoint';
  static const String knockProtocol = 'protocol';
  static const String knockPayload = 'payload';
  static const String knockExpectedResponse = 'expected_response';
  static const String knockTimeout = 'timeout_ms';

  static const String junkPacketCount = 'Jc';
  static const String junkPacketMinSize = 'Jmin';
  static const String junkPacketMaxSize = 'Jmax';
  static const String initPacketJunkSize = 'S1';
  static const String responsePacketJunkSize = 'S2';
  static const String cookieReplyPacketJunkSize = 'S3';
  static const String transportPacketJunkSize = 'S4';
  static const String initPacketMagicHeader = 'H1';
  static const String responsePacketMagicHeader = 'H2';
  static const String underloadPacketMagicHeader = 'H3';
  static const String transportPacketMagicHeader = 'H4';
  static const String specialJunk1 = 'I1';
  static const String specialJunk2 = 'I2';
  static const String specialJunk3 = 'I3';
  static const String specialJunk4 = 'I4';
  static const String specialJunk5 = 'I5';
  static const String headerProtectionKey = 'HeaderProtectionKey';
  static const String contentPaddingAddition = 'ContentPaddingAddition';
  static const String rekeyAfterTime = 'RekeyAfterTime';
  static const String rekeyTimeout = 'RekeyTimeout';
  static const String rejectAfterTime = 'RejectAfterTime';
  static const String keepaliveTimeout = 'KeepaliveTimeout';
  static const String maxHandshakeAttempts = 'MaxHandshakeAttempts';
  static const String randomTrailers = 'RandomTrailers';
  static const String disableCookies = 'DisableCookies';

  /// The original's `awgProtocolKeys()`, in the order the templates write them.
  static const Set<String> awgProtocolKeys = {
    junkPacketCount,
    junkPacketMinSize,
    junkPacketMaxSize,
    initPacketJunkSize,
    responsePacketJunkSize,
    cookieReplyPacketJunkSize,
    transportPacketJunkSize,
    initPacketMagicHeader,
    responsePacketMagicHeader,
    underloadPacketMagicHeader,
    transportPacketMagicHeader,
    specialJunk1,
    specialJunk2,
    specialJunk3,
    specialJunk4,
    specialJunk5,
    headerProtectionKey,
    contentPaddingAddition,
    rekeyAfterTime,
    rekeyTimeout,
    rejectAfterTime,
    keepaliveTimeout,
    maxHandshakeAttempts,
    randomTrailers,
    disableCookies,
  };

  /// The original's `hasAwg3Markers`: any of them raises the version, and with
  /// it the keepalive range.
  static const List<String> awg3Keys = [
    headerProtectionKey,
    contentPaddingAddition,
    rekeyAfterTime,
    rekeyTimeout,
    rejectAfterTime,
    keepaliveTimeout,
    maxHandshakeAttempts,
  ];
}

/// Beside the original's `hostName`, `userName`, `cert` and `password`, which
/// carry its certificate access, the rest is a third-party server's. Shared
/// with the Kotlin module.
abstract final class Ikev2Keys {
  /// `certificate`, `eap` or `psk`. Absent is the original's certificate.
  static const String auth = 'auth';
  static const String eapUser = 'eap_user';
  static const String eapPassword = 'eap_password';
  static const String psk = 'psk';
  static const String localId = 'local_id';
  static const String remoteId = 'remote_id';
  static const String serverCa = 'server_ca';
  static const String bundle = 'bundle';
  static const String bundlePassword = 'bundle_password';
  static const String excludeLocalRoutes = 'exclude_local_routes';
}

abstract final class Ikev2AuthNames {
  static const String certificate = 'certificate';
  static const String eap = 'eap';
  static const String psk = 'psk';
}

/// As xray-core spells them.
abstract final class XrayKeys {
  static const String inbounds = 'inbounds';
  static const String outbounds = 'outbounds';
  static const String port = 'port';
  static const String protocol = 'protocol';
  static const String settings = 'settings';
  static const String socks = 'socks';
}

/// Case-sensitive, as in the original.
abstract final class WireGuardConfKeys {
  static const String privateKey = 'PrivateKey';
  static const String address = 'Address';
  static const String publicKey = 'PublicKey';
  static const String presharedKey = 'PresharedKey';
  static const String preSharedKey = 'PreSharedKey';
  static const String allowedIps = 'AllowedIPs';
  static const String endpoint = 'Endpoint';
  static const String persistentKeepalive = 'PersistentKeepalive';
  static const String mtu = 'MTU';
  static const String dns = 'DNS';
}

/// The original's `protocolConstants.h`, minus its per-platform MTU: the MTU is
/// measured where the tunnel runs instead.
abstract final class ProtocolDefaults {
  static const String wireGuardPort = '51820';
  static const String awgPort = '55424';
  static const String persistentKeepAlive = '25';

  static const String primaryDns = '1.1.1.1';
  static const String secondaryDns = '1.0.0.1';

  /// AmneziaWG 3.1 jitters the interval, so it is a range passed as a string.
  static const String awgPersistentKeepAlive = '25-35';

  static const String subnetAddress = '10.8.1.0';
  static const String subnetCidr = '24';
  static const String subnetMask = '255.255.255.0';

  static const String awgProtocolVersion = '3.1';
  static const String initPacketMagicHeader = '1';
  static const String responsePacketMagicHeader = '2';
  static const String underloadPacketMagicHeader = '3';
  static const String transportPacketMagicHeader = '4';
  static const String contentPaddingAddition = '10-100';
  static const String rekeyAfterTime = '100-120';
  static const String rekeyTimeout = '3-7';
  static const String rejectAfterTime = '150-180';
  static const String keepaliveTimeout = '5-15';
  static const String maxHandshakeAttempts = '15-20';
  static const String randomTrailers = 'on';
  static const String disableCookies = 'on';
}
