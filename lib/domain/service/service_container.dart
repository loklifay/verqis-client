/// Not a `DockerContainer`: it names no protocol, and a dummy protocol would
/// leak into every switch. The original keeps it in the same `containers`
/// array, AmneziaDNS included.
enum ServiceContainer {
  sftp('amnezia-sftp', 'sftp', 'sftp'),
  socks5Proxy('amnezia-socks5proxy', 'socks5proxy', 'socks5_proxy'),
  mtProxy('amnezia-mtproxy', 'mtproxy', 'mtproxy'),
  telemt('amnezia-telemt', 'telemt', 'telemt'),
  tProxy('amnezia-tproxy', 'tproxy', 'tproxy'),
  torWebsite('amnezia-torwebsite', 'torwebsite', 'website_tor'),
  amneziaDns('amnezia-dns', 'dns', 'dns');

  const ServiceContainer(this.wireName, this.settingsKey, this.scriptFolder);

  /// `"amnezia-"` plus the lowercased enum key of the original, hence no
  /// separator inside `socks5proxy`.
  final String wireName;

  /// The protocol string, not the container name.
  final String settingsKey;

  /// Follows neither name above: the original maps it by hand.
  final String scriptFolder;

  static ServiceContainer? fromWireName(String name) {
    for (final service in ServiceContainer.values) {
      if (service.wireName == name) return service;
    }
    return null;
  }

  /// SFTP, the Tor site and the resolver start everything from their image.
  bool get hasStartupScript => switch (this) {
    ServiceContainer.socks5Proxy ||
    ServiceContainer.mtProxy ||
    ServiceContainer.telemt ||
    ServiceContainer.tProxy => true,
    ServiceContainer.sftp ||
    ServiceContainer.torWebsite ||
    ServiceContainer.amneziaDns => false,
  };

  /// `sh` where the original uses it: a proxy image need not carry `bash`.
  String get scriptShell => switch (this) {
    ServiceContainer.socks5Proxy ||
    ServiceContainer.mtProxy ||
    ServiceContainer.telemt ||
    ServiceContainer.tProxy => 'sh',
    ServiceContainer.sftp ||
    ServiceContainer.torWebsite ||
    ServiceContainer.amneziaDns => 'bash',
  };

  /// The Telegram proxies print their secret and links, the Tor site its onion
  /// address.
  bool get reportsBackOnInstall => switch (this) {
    ServiceContainer.mtProxy ||
    ServiceContainer.telemt ||
    ServiceContainer.tProxy ||
    ServiceContainer.torWebsite => true,
    ServiceContainer.sftp ||
    ServiceContainer.socks5Proxy ||
    ServiceContainer.amneziaDns => false,
  };

  /// Binds its TCP port the moment `start.sh` runs, so a port with no listener
  /// right after startup means the script crashed. tProxy is out: its Caddy
  /// waits on an ACME certificate before it serves.
  bool get bindsPortOnStart => switch (this) {
    ServiceContainer.socks5Proxy ||
    ServiceContainer.mtProxy ||
    ServiceContainer.telemt => true,
    ServiceContainer.sftp ||
    ServiceContainer.tProxy ||
    ServiceContainer.torWebsite ||
    ServiceContainer.amneziaDns => false,
  };

  /// The resolver's refusals are written into the container it already runs in.
  bool get hasSettings => this != ServiceContainer.amneziaDns;

  /// None for the Tor site (onion address) and the resolver (inside
  /// `amnezia-dns-net`). TProxy publishes a second one, for ACME, under its own key.
  String? get defaultPort => switch (this) {
    ServiceContainer.sftp => '222',
    ServiceContainer.socks5Proxy => '38080',
    ServiceContainer.mtProxy ||
    ServiceContainer.telemt ||
    ServiceContainer.tProxy => '443',
    ServiceContainer.torWebsite || ServiceContainer.amneziaDns => null,
  };
}
