import 'package:verqis_client/data/traffic/dns_transport_effect.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

DnsTransportEffect effectOf(
  TrafficPolicy policy, {
  String primaryResolver = '1.1.1.1',
  VpnProtocol protocol = VpnProtocol.awg,
  bool onDesktop = true,
  bool viaProxy = false,
}) => dnsTransportEffect(
  policy,
  primaryResolver: primaryResolver,
  protocol: protocol,
  onDesktop: onDesktop,
  viaProxy: viaProxy,
);

void main() {
  final TrafficPolicy https = TrafficPolicy(dnsTransport: DnsTransport.https);

  test('nothing chosen is nothing to say', () {
    expect(effectOf(TrafficPolicy.empty), DnsTransportEffect.off);
  });

  /// No authority certifies a private address, such as AmneziaDNS's.
  group('a resolver no certificate could name', () {
    test('AmneziaDNS inside the server is one', () {
      expect(
        effectOf(https, primaryResolver: '172.29.172.254'),
        DnsTransportEffect.privateResolver,
      );
    });

    test('so is a resolver on the local network or on this machine', () {
      for (final resolver in ['192.168.0.1', '10.0.0.53', '127.0.0.1', '::1']) {
        expect(
          effectOf(https, primaryResolver: resolver),
          DnsTransportEffect.privateResolver,
          reason: resolver,
        );
      }
    });

    /// The original writes the exporting device's own resolvers into every key.
    test('a public resolver a key brought is not one', () {
      expect(
        effectOf(https, primaryResolver: '9.9.9.9'),
        DnsTransportEffect.throughTheTunnel,
      );
    });
  });

  group('the WireGuard family', () {
    /// The resolver inside the router artifact speaks both itself.
    test('carries TLS and HTTPS on a phone', () {
      expect(
        effectOf(https, onDesktop: false),
        DnsTransportEffect.throughTheTunnel,
      );
      expect(
        effectOf(
          TrafficPolicy(dnsTransport: DnsTransport.tls),
          onDesktop: false,
        ),
        DnsTransportEffect.throughTheTunnel,
      );
    });

    /// That artifact has no QUIC stack.
    test('says that QUIC is not carried there', () {
      expect(
        effectOf(
          TrafficPolicy(dnsTransport: DnsTransport.quic),
          onDesktop: false,
        ),
        DnsTransportEffect.phoneNoQuic,
      );
    });

    test('sends the queries through the tunnel by default', () {
      expect(effectOf(https), DnsTransportEffect.throughTheTunnel);
    });

    test('sends them past it where the unlisted rest goes past it', () {
      final policy = https.copyWith(
        rulesEnabled: true,
        defaultDirection: RuleDirection.bypass,
      );

      expect(effectOf(policy), DnsTransportEffect.pastTheTunnel);
    });

    test('keeps them inside where no query may leave past the tunnel', () {
      final policy = https.copyWith(
        rulesEnabled: true,
        defaultDirection: RuleDirection.bypass,
        tunnelOnlyDns: true,
      );

      expect(effectOf(policy), DnsTransportEffect.throughTheTunnel);
    });

    test('a default nothing acts on leaves them inside', () {
      final policy = https.copyWith(defaultDirection: RuleDirection.bypass);

      expect(effectOf(policy), DnsTransportEffect.throughTheTunnel);
    });

    test(
      'sends them past it where only the chosen applications are inside',
      () {
        final policy = https.copyWith(
          appsEnabled: true,
          appsMode: AppsMode.onlyListed,
          appPaths: const [r'C:\Program Files\Browser\browser.exe'],
        );

        expect(effectOf(policy), DnsTransportEffect.pastTheTunnel);
      },
    );
  });

  /// The proxy port forwards names with plain DNS whatever is chosen, so the
  /// screen must not promise the transport is in effect.
  group('the proxy port', () {
    test('does not apply the chosen transport', () {
      expect(effectOf(https, viaProxy: true), DnsTransportEffect.proxyPlain);
    });

    test('says so even where the resolver could be encrypted', () {
      expect(
        effectOf(https, primaryResolver: '9.9.9.9', viaProxy: true),
        DnsTransportEffect.proxyPlain,
      );
    });

    test('has nothing to say when nothing encrypted was chosen', () {
      expect(
        effectOf(TrafficPolicy.empty, viaProxy: true),
        DnsTransportEffect.off,
      );
    });
  });

  group('the XRay core', () {
    test('has no DNS-over-TLS at all', () {
      final policy = TrafficPolicy(dnsTransport: DnsTransport.tls);

      expect(
        effectOf(policy, protocol: VpnProtocol.xray),
        DnsTransportEffect.xrayNoTls,
      );
      expect(effectOf(policy), DnsTransportEffect.throughTheTunnel);
    });

    /// The core dials DNS-over-QUIC through the system, around the tunnel.
    test('dials DNS-over-QUIC past the tunnel whatever the rules say', () {
      final policy = TrafficPolicy(dnsTransport: DnsTransport.quic);

      expect(
        effectOf(policy, protocol: VpnProtocol.xray),
        DnsTransportEffect.xrayPastTheTunnel,
      );
    });

    test('leaves DNS-over-QUIC out where no query may leave the tunnel', () {
      final policy = TrafficPolicy(
        dnsTransport: DnsTransport.quic,
        tunnelOnlyDns: true,
      );

      expect(
        effectOf(policy, protocol: VpnProtocol.xray),
        DnsTransportEffect.xrayNoQuicInTunnel,
      );
    });

    test('routes DNS-over-HTTPS the way everything else goes', () {
      expect(
        effectOf(https, protocol: VpnProtocol.ssXray),
        DnsTransportEffect.throughTheTunnel,
      );
      expect(
        effectOf(
          https.copyWith(
            rulesEnabled: true,
            defaultDirection: RuleDirection.bypass,
          ),
          protocol: VpnProtocol.xray,
        ),
        DnsTransportEffect.pastTheTunnel,
      );
    });

    test('acts on a phone as it does on a desktop', () {
      expect(
        effectOf(https, protocol: VpnProtocol.xray, onDesktop: false),
        DnsTransportEffect.throughTheTunnel,
      );
    });
  });

  test('under the network\'s DNS the chosen encryption does not act', () {
    expect(
      effectOf(https.copyWith(systemDns: true)),
      DnsTransportEffect.systemDns,
    );
    expect(
      effectOf(https.copyWith(systemDns: true), onDesktop: false),
      isNot(DnsTransportEffect.systemDns),
    );
  });
}
