/// Hides the names from the network the query crosses, not from whoever
/// answers.
enum DnsTransport {
  plain,
  tls,

  /// The only transport the XRay core also carries.
  https,

  quic;

  bool get isEncrypted => this != plain;

  int get port => switch (this) {
    DnsTransport.plain => 53,
    DnsTransport.tls => 853,
    DnsTransport.https => 443,
    DnsTransport.quic => 853,
  };
}
