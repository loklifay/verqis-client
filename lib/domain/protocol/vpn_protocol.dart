/// Protocol and container names are the wire format of every Amnezia config,
/// so they are spelled out and not derived from the enum names.
enum VpnProtocol {
  awg('awg'),
  wireGuard('wireguard'),
  xray('xray'),
  ssXray('ssxray'),

  /// Raised by Android itself from a provisioned profile, on Android 13 and up.
  ikev2('ikev2'),
  openVpn('openvpn'),

  /// No server: carries the DPI bypass alone.
  local('local');

  const VpnProtocol(this.wireName);

  final String wireName;

  static VpnProtocol? fromWireName(String name) {
    for (final protocol in VpnProtocol.values) {
      if (protocol.wireName == name) return protocol;
    }
    return null;
  }

  String get configDataKey => '${wireName}_config_data';

  /// IKEv2 is Android-only: the desktop service has no client for it.
  bool get isSupportedOnDesktop => switch (this) {
    VpnProtocol.awg ||
    VpnProtocol.wireGuard ||
    VpnProtocol.xray ||
    VpnProtocol.ssXray => true,
    VpnProtocol.ikev2 || VpnProtocol.openVpn || VpnProtocol.local => false,
  };

  bool get isSupportedByTunnel => switch (this) {
    VpnProtocol.awg ||
    VpnProtocol.wireGuard ||
    VpnProtocol.xray ||
    VpnProtocol.ssXray ||
    VpnProtocol.ikev2 ||
    VpnProtocol.local => true,
    VpnProtocol.openVpn => false,
  };

  /// The Android engines that ask a new flow's owner under strict split
  /// tunnelling: the AmneziaWG router and the XRay `tun` inbound.
  bool get gatesStrictSplit => switch (this) {
    VpnProtocol.awg ||
    VpnProtocol.wireGuard ||
    VpnProtocol.xray ||
    VpnProtocol.ssXray => true,
    VpnProtocol.ikev2 || VpnProtocol.openVpn || VpnProtocol.local => false,
  };

  bool get runsOnXray => this == VpnProtocol.xray || this == VpnProtocol.ssXray;

  /// The system holds the tunnel: the app's rules, resolver and counters never
  /// reach it.
  bool get runsInSystem => this == VpnProtocol.ikev2;

  /// False only for a session raised to rewrite the handshakes leaving the device.
  bool get carriesTraffic => this != VpnProtocol.local;
}

enum DockerContainer {
  awg('amnezia-awg', VpnProtocol.awg),
  awg2('amnezia-awg2', VpnProtocol.awg),

  /// A second AmneziaWG entrance with its own set, port and subnet. Verqis's
  /// own, so named apart from the original's `amnezia-*` sequence.
  awgAlt('verqis-awg-alt', VpnProtocol.awg),
  wireGuard('amnezia-wireguard', VpnProtocol.wireGuard),
  xray('amnezia-xray', VpnProtocol.xray),
  ssXray('amnezia-ssxray', VpnProtocol.ssXray),

  /// Connected to, never installed: the original's image is unmaintained.
  ipsec('amnezia-ipsec', VpnProtocol.ikev2),
  openVpn('amnezia-openvpn', VpnProtocol.openVpn),

  /// The session running entirely on this device, named like a container because
  /// everything downstream is addressed by one.
  local('local', VpnProtocol.local);

  const DockerContainer(this.wireName, this.protocol);

  final String wireName;
  final VpnProtocol protocol;

  /// The containers standing on a `wg` interface, which most patches reach into.
  static const Set<DockerContainer> wireGuardFamily = {
    awg2,
    awg,
    awgAlt,
    wireGuard,
  };

  /// False only for the local session.
  bool get publishesPort => switch (this) {
    DockerContainer.awg ||
    DockerContainer.awg2 ||
    DockerContainer.awgAlt ||
    DockerContainer.wireGuard ||
    DockerContainer.xray ||
    DockerContainer.ssXray ||
    DockerContainer.ipsec ||
    DockerContainer.openVpn => true,
    DockerContainer.local => false,
  };

  /// False only for the local session.
  bool get runsOnServer => this != DockerContainer.local;

  /// The original reads a container it does not know as none at all.
  bool get knownToOriginal => switch (this) {
    DockerContainer.awgAlt || DockerContainer.local => false,
    DockerContainer.awg ||
    DockerContainer.awg2 ||
    DockerContainer.wireGuard ||
    DockerContainer.xray ||
    DockerContainer.ssXray ||
    DockerContainer.ipsec ||
    DockerContainer.openVpn => true,
  };

  /// XRay and Shadowsocks terminate inside the core, so a machine without the
  /// device can still take those.
  bool get needsTunDevice => switch (this) {
    DockerContainer.awg ||
    DockerContainer.awg2 ||
    DockerContainer.awgAlt ||
    DockerContainer.wireGuard ||
    DockerContainer.openVpn => true,
    DockerContainer.xray ||
    DockerContainer.ssXray ||
    DockerContainer.ipsec ||
    DockerContainer.local => false,
  };

  /// The names older clients gave the containers that are Verqis's own.
  static const Map<String, DockerContainer> legacyWireNames = {
    'amnezia-awg-alt': awgAlt,
  };

  /// [name] as this client calls it, a legacy name becomes the current one.
  static String currentWireName(String name) =>
      legacyWireNames[name]?.wireName ?? name;

  /// The name an older client gave this container, if it was another.
  String? get legacyWireName {
    for (final MapEntry(:key, :value) in legacyWireNames.entries) {
      if (value == this) return key;
    }
    return null;
  }

  /// Takes the legacy names too: a backup or a machine may still carry one.
  static DockerContainer? fromWireName(String name) {
    for (final container in DockerContainer.values) {
      if (container.wireName == name) return container;
    }
    return legacyWireNames[name];
  }
}
