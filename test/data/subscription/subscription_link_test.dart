import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/subscription/subscription_link.dart';

const String _address = 'https://panel.example/sub/token?format=raw';

String get _escaped => Uri.encodeComponent(_address);

void main() {
  group('another client\'s link to a subscription', () {
    test('Happ carries the address after add/ as it is', () {
      expect(unwrapSubscriptionLink('happ://add/$_address'), (
        address: _address,
        name: null,
      ));
    });

    test('a path link may escape it and name it in a fragment', () {
      expect(unwrapSubscriptionLink('streisand://import/$_escaped#Provider'), (
        address: _address,
        name: 'Provider',
      ));
      expect(unwrapSubscriptionLink('v2raytun://import/$_address'), (
        address: _address,
        name: null,
      ));
    });

    test('a query link takes url= to &name=, its own query kept', () {
      expect(
        unwrapSubscriptionLink(
          'clash://install-config?url=$_address&name=My%20VPN',
        ),
        (address: _address, name: 'My VPN'),
      );
      expect(
        unwrapSubscriptionLink(
          'sing-box://import-remote-profile?url=$_escaped#Provider',
        ),
        (address: _address, name: 'Provider'),
      );
    });

    test('Karing names resolvers for the server names beside the address', () {
      final link =
          'karing://install-config?url=$_escaped'
          '&outbound-dns=tls://8.8.8.8,https://dns.example/dns-query,'
          'https://1.1.1.1/dns-query&name=Provider';

      expect(unwrapSubscriptionLink(link), (
        address: _address,
        name: 'Provider',
      ));
      expect(subscriptionResolversOf(link), [
        'tls://8.8.8.8:853',
        'https://1.1.1.1:443/dns-query',
      ]);
    });

    test('a link that names no resolvers leaves the built-in ones', () {
      expect(
        subscriptionResolversOf('clash://install-config?url=$_address'),
        isEmpty,
      );
      expect(subscriptionResolversOf(_address), isEmpty);
    });

    test('v2rayNG escapes the name into the address', () {
      expect(
        unwrapSubscriptionLink('v2rayng://install-sub/?url=$_escaped%23Mine'),
        (address: _address, name: 'Mine'),
      );
    });

    test('Shadowrocket carries it raw or in base64', () {
      final encoded = base64.encode(utf8.encode(_address));
      expect(unwrapSubscriptionLink('sub://$encoded'), (
        address: _address,
        name: null,
      ));
      expect(unwrapSubscriptionLink('sub://$_address'), (
        address: _address,
        name: null,
      ));
    });

    test('an Outline dynamic key is its https address', () {
      expect(
        unwrapSubscriptionLink(
          'ssconf://keys.example:8443/k/token.json#My%20Server',
        ),
        (address: 'https://keys.example:8443/k/token.json', name: 'My Server'),
      );
    });

    test('is nothing when what it carries is not https', () {
      expect(
        unwrapSubscriptionLink('happ://add/http://panel.example/sub'),
        null,
      );
      expect(unwrapSubscriptionLink('happ://crypt4/abcdef'), null);
      expect(unwrapSubscriptionLink('vless://id@host:443'), null);
      expect(unwrapSubscriptionLink('clash://install-config?name=x'), null);
    });
  });

  group('what to subscribe to', () {
    test('an https address is taken as typed', () async {
      expect(await readSubscriptionAddress('  $_address '), (
        address: _address,
        name: null,
      ));
    });

    test('an incy add link opens to its address', () async {
      expect(await readSubscriptionAddress('incy://add/$_address'), (
        address: _address,
        name: null,
      ));
    });

    test('a config is no subscription', () async {
      expect(await readSubscriptionAddress('vless://id@host:443'), null);
    });
  });
}
