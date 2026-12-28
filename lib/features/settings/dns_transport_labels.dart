import '../../data/traffic/dns_transport_effect.dart';
import '../../domain/traffic/dns_transport.dart';
import '../../l10n/app_localizations.dart';

String dnsTransportName(AppLocalizations l10n, DnsTransport transport) =>
    switch (transport) {
      DnsTransport.plain => l10n.dnsTransportPlain,
      DnsTransport.tls => l10n.dnsTransportTls,
      DnsTransport.https => l10n.dnsTransportHttps,
      DnsTransport.quic => l10n.dnsTransportQuic,
    };

String dnsTransportCaption(AppLocalizations l10n, DnsTransport transport) =>
    switch (transport) {
      DnsTransport.plain => l10n.dnsTransportPlainCaption,
      DnsTransport.tls => l10n.dnsTransportTlsCaption,
      DnsTransport.https => l10n.dnsTransportHttpsCaption,
      DnsTransport.quic => l10n.dnsTransportQuicCaption,
    };

String dnsTransportDescription(AppLocalizations l10n, DnsTransport transport) =>
    switch (transport) {
      DnsTransport.plain => l10n.dnsTransportPlainMessage,
      DnsTransport.tls => l10n.dnsTransportTlsMessage,
      DnsTransport.https => l10n.dnsTransportHttpsMessage,
      DnsTransport.quic => l10n.dnsTransportQuicMessage,
    };

/// Null where nothing was chosen.
String? dnsTransportEffectMessage(
  AppLocalizations l10n,
  DnsTransportEffect effect,
) => switch (effect) {
  DnsTransportEffect.off => null,
  DnsTransportEffect.privateResolver => l10n.dnsTransportPrivateResolver,
  DnsTransportEffect.proxyPlain => l10n.dnsTransportProxyPlain,
  DnsTransportEffect.systemDns => l10n.dnsTransportSystemDns,
  DnsTransportEffect.phoneNoQuic => l10n.dnsTransportPhoneNoQuic,
  DnsTransportEffect.xrayNoTls => l10n.dnsTransportXrayNoTls,
  DnsTransportEffect.xrayPastTheTunnel => l10n.dnsTransportXrayPastTheTunnel,
  DnsTransportEffect.xrayNoQuicInTunnel => l10n.dnsTransportXrayNoQuicInTunnel,
  DnsTransportEffect.throughTheTunnel => l10n.dnsTransportThroughTheTunnel,
  DnsTransportEffect.pastTheTunnel => l10n.dnsTransportPastTheTunnel,
};

bool dnsTransportActs(DnsTransportEffect effect) => switch (effect) {
  DnsTransportEffect.off ||
  DnsTransportEffect.privateResolver ||
  DnsTransportEffect.proxyPlain ||
  DnsTransportEffect.systemDns ||
  DnsTransportEffect.phoneNoQuic ||
  DnsTransportEffect.xrayNoTls ||
  DnsTransportEffect.xrayNoQuicInTunnel => false,
  DnsTransportEffect.xrayPastTheTunnel ||
  DnsTransportEffect.throughTheTunnel ||
  DnsTransportEffect.pastTheTunnel => true,
};
