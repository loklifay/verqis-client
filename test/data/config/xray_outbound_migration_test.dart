import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/xray_outbound_migration.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _migrated(Map<String, Object?> outbound) => readObjectList(
  withCurrentOutbounds(<String, Object?>{
    'outbounds': <Object?>[outbound],
  }),
  'outbounds',
).single;

Map<String, Object?> _sockoptOf(Map<String, Object?> outbound) =>
    readObject(readObject(outbound, 'streamSettings'), 'sockopt');

void main() {
  group('a blackhole', () {
    test('becomes a freedom that blocks at once and keeps its tag', () {
      expect(
        _migrated(<String, Object?>{
          'protocol': 'blackhole',
          'tag': 'block',
          'streamSettings': <String, Object?>{'network': 'tcp'},
        }),
        <String, Object?>{
          'protocol': 'freedom',
          'tag': 'block',
          'settings': <String, Object?>{
            'firewall': <Object?>[
              <String, Object?>{
                'action': 'block',
                'delay': 0,
                'logLevel': 'none',
              },
            ],
          },
        },
      );
    });

    test('keeps the answer it gave', () {
      final firewall = readObjectList(
        readObject(
          _migrated(<String, Object?>{
            'protocol': 'blackhole',
            'settings': <String, Object?>{
              'response': <String, Object?>{'type': 'HTTP'},
            },
          }),
          'settings',
        ),
        'firewall',
      ).single;

      expect(firewall['reply'], <String, Object?>{'type': 'http'});
    });

    test('with an answer the core does not know is left for it to refuse', () {
      final outbound = <String, Object?>{
        'protocol': 'blackhole',
        'settings': <String, Object?>{
          'response': <String, Object?>{'type': 'teapot'},
        },
      };

      expect(_migrated(outbound), outbound);
    });
  });

  group('a freedom', () {
    test('takes its strategy to the socket', () {
      final outbound = _migrated(<String, Object?>{
        'protocol': 'freedom',
        'settings': <String, Object?>{'domainStrategy': 'UseIPv4'},
        'streamSettings': <String, Object?>{
          'sockopt': <String, Object?>{'domainStrategy': 'UseIP', 'mark': 255},
        },
      });

      expect(_sockoptOf(outbound), <String, Object?>{
        'domainStrategy': 'UseIPv4',
        'mark': 255,
      });
      expect(readObject(outbound, 'settings'), isEmpty);
    });

    test("prefers the outbound's own strategy, then the newer key", () {
      final outbound = _migrated(<String, Object?>{
        'protocol': 'freedom',
        'targetStrategy': 'ForceIPv6',
        'settings': <String, Object?>{
          'targetStrategy': 'UseIPv4',
          'domainStrategy': 'UseIP',
        },
      });

      expect(_sockoptOf(outbound)['domainStrategy'], 'ForceIPv6');
      expect(outbound, isNot(contains('targetStrategy')));
      expect(readObject(outbound, 'settings'), isEmpty);
    });

    test('dropping AsIs leaves the socket alone', () {
      final outbound = _migrated(<String, Object?>{
        'protocol': 'freedom',
        'settings': <String, Object?>{'domainStrategy': 'AsIs'},
      });

      expect(outbound, <String, Object?>{
        'protocol': 'freedom',
        'settings': <String, Object?>{},
      });
    });

    test('without a strategy is left as it came', () {
      final outbound = <String, Object?>{
        'protocol': 'freedom',
        'tag': 'direct',
      };

      expect(_migrated(outbound), same(outbound));
    });
  });

  group('a proxy kept in a list', () {
    test('a VLESS server and its user move into the settings', () {
      expect(
        _migrated(<String, Object?>{
          'protocol': 'vless',
          'tag': 'proxy',
          'settings': <String, Object?>{
            'vnext': <Object?>[
              <String, Object?>{
                'address': 'vpn.example.org',
                'port': 443,
                'users': <Object?>[
                  <String, Object?>{
                    'id': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
                    'encryption': 'none',
                    'flow': 'xtls-rprx-vision',
                  },
                ],
              },
            ],
          },
          'streamSettings': <String, Object?>{'network': 'raw'},
        }),
        <String, Object?>{
          'protocol': 'vless',
          'tag': 'proxy',
          'settings': <String, Object?>{
            'address': 'vpn.example.org',
            'port': 443,
            'id': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
            'encryption': 'none',
            'flow': 'xtls-rprx-vision',
          },
          'streamSettings': <String, Object?>{'network': 'raw'},
        },
      );
    });

    test('a Shadowsocks server carries its credentials itself', () {
      expect(
        readObject(
          _migrated(<String, Object?>{
            'protocol': 'shadowsocks',
            'settings': <String, Object?>{
              'servers': <Object?>[
                <String, Object?>{
                  'address': '203.0.113.7',
                  'port': 8388,
                  'method': 'aes-256-gcm',
                  'password': 's3cret',
                },
              ],
            },
          }),
          'settings',
        ),
        <String, Object?>{
          'address': '203.0.113.7',
          'port': 8388,
          'method': 'aes-256-gcm',
          'password': 's3cret',
        },
      );
    });

    test('an HTTP proxy keeps its headers beside the user', () {
      expect(
        readObject(
          _migrated(<String, Object?>{
            'protocol': 'http',
            'settings': <String, Object?>{
              'servers': <Object?>[
                <String, Object?>{
                  'address': '198.51.100.9',
                  'port': 3128,
                  'users': <Object?>[
                    <String, Object?>{'user': 'me', 'pass': 'secret'},
                  ],
                },
              ],
              'headers': <String, Object?>{'X-Token': 't'},
            },
          }),
          'settings',
        ),
        <String, Object?>{
          'address': '198.51.100.9',
          'port': 3128,
          'user': 'me',
          'pass': 'secret',
          'headers': <String, Object?>{'X-Token': 't'},
        },
      );
    });

    test('a SOCKS proxy without a user needs none', () {
      expect(
        readObject(
          _migrated(<String, Object?>{
            'protocol': 'socks',
            'settings': <String, Object?>{
              'servers': <Object?>[
                <String, Object?>{'address': '127.0.0.1', 'port': 1080},
              ],
            },
          }),
          'settings',
        ),
        <String, Object?>{'address': '127.0.0.1', 'port': 1080},
      );
    });

    test('a flat address wins over the list, as in the core', () {
      expect(
        readObject(
          _migrated(<String, Object?>{
            'protocol': 'trojan',
            'settings': <String, Object?>{
              'address': 'new.example.org',
              'port': 443,
              'password': 'p',
              'servers': <Object?>[
                <String, Object?>{'address': 'old.example.org', 'port': 443},
              ],
            },
          }),
          'settings',
        ),
        <String, Object?>{
          'address': 'new.example.org',
          'port': 443,
          'password': 'p',
        },
      );
    });

    test('two servers are left for the import to refuse', () {
      final document = <String, Object?>{
        'outbounds': <Object?>[
          <String, Object?>{
            'protocol': 'trojan',
            'settings': <String, Object?>{
              'servers': <Object?>[
                <String, Object?>{'address': 'a.example.org', 'port': 443},
                <String, Object?>{'address': 'b.example.org', 'port': 443},
              ],
            },
          },
        ],
      };

      expect(withCurrentProxies(document), same(document));
      expect(crowdedServerList(document), 'servers');
    });

    test('two users of one server are named as the list too many', () {
      final document = <String, Object?>{
        'outbounds': <Object?>[
          <String, Object?>{
            'protocol': 'vmess',
            'settings': <String, Object?>{
              'vnext': <Object?>[
                <String, Object?>{
                  'address': 'vpn.example.org',
                  'port': 443,
                  'users': <Object?>[
                    <String, Object?>{'id': 'a'},
                    <String, Object?>{'id': 'b'},
                  ],
                },
              ],
            },
          },
        ],
      };

      expect(withCurrentProxies(document), same(document));
      expect(crowdedServerList(document), 'users');
    });

    test('a document already flat is handed back as it is', () {
      final document = <String, Object?>{
        'outbounds': <Object?>[
          <String, Object?>{
            'protocol': 'vless',
            'settings': <String, Object?>{
              'address': 'vpn.example.org',
              'port': 443,
              'id': 'a',
            },
          },
          <String, Object?>{'protocol': 'freedom', 'tag': 'direct'},
        ],
      };

      expect(withCurrentProxies(document), same(document));
      expect(crowdedServerList(document), isNull);
    });
  });

  group('a proxy nested again for the original', () {
    for (final (protocol, settings) in <(String, Map<String, Object?>)>[
      (
        'vless',
        <String, Object?>{
          'vnext': <Object?>[
            <String, Object?>{
              'address': 'vpn.example.org',
              'port': 443,
              'users': <Object?>[
                <String, Object?>{'id': 'a', 'encryption': 'none'},
              ],
            },
          ],
        },
      ),
      (
        'trojan',
        <String, Object?>{
          'servers': <Object?>[
            <String, Object?>{
              'address': 'vpn.example.org',
              'port': 443,
              'password': 'p',
            },
          ],
        },
      ),
      (
        'http',
        <String, Object?>{
          'headers': <String, Object?>{'X-Token': 't'},
          'servers': <Object?>[
            <String, Object?>{
              'address': 'vpn.example.org',
              'port': 3128,
              'users': <Object?>[
                <String, Object?>{'user': 'me', 'pass': 'secret'},
              ],
            },
          ],
        },
      ),
      (
        'socks',
        <String, Object?>{
          'servers': <Object?>[
            <String, Object?>{'address': '127.0.0.1', 'port': 1080},
          ],
        },
      ),
    ]) {
      test('$protocol comes back as it was before it was flattened', () {
        final nested = <String, Object?>{
          'outbounds': <Object?>[
            <String, Object?>{'protocol': protocol, 'settings': settings},
          ],
        };

        expect(withLegacyProxies(withCurrentProxies(nested)), nested);
      });
    }
  });

  test('XHTTP session fields take the names since June 2026', () {
    Object? xhttpOf(Map<String, Object?> settings) => readObject(
      currentProxy({
        'protocol': 'vless',
        'streamSettings': {'network': 'xhttp', 'xhttpSettings': settings},
      }),
      'streamSettings',
    )['xhttpSettings'];

    expect(
      xhttpOf(const {
        'path': '/x',
        'sessionKey': 'top',
        'extra': {'sessionPlacement': 'cookie', 'sessionKey': 'k'},
      }),
      {
        'path': '/x',
        'sessionIDKey': 'top',
        'extra': {'sessionIDPlacement': 'cookie', 'sessionIDKey': 'k'},
      },
    );
    expect(
      xhttpOf(const {
        'extra': {'sessionKey': 'old', 'sessionIDKey': 'new'},
      }),
      {
        'extra': {'sessionIDKey': 'new'},
      },
    );
  });

  group('a Mux on top of the outbound', () {
    test('moves into the VLESS settings with the old default', () {
      expect(
        _migrated(<String, Object?>{
          'protocol': 'vless',
          'settings': <String, Object?>{
            'address': 'vpn.example.org',
            'id': 'a',
          },
          'mux': <String, Object?>{'enabled': true, 'xudpConcurrency': 16},
        }),
        <String, Object?>{
          'protocol': 'vless',
          'settings': <String, Object?>{
            'address': 'vpn.example.org',
            'id': 'a',
            'multiplex': <String, Object?>{
              'maxInnerConns': 8,
              'xudpMaxInnerConns': 16,
            },
          },
        },
      );
    });

    test('a negative concurrency keeps TCP past it', () {
      final settings = readObject(
        _migrated(<String, Object?>{
          'protocol': 'vmess',
          'settings': <String, Object?>{'address': 'vpn.example.org'},
          'mux': <String, Object?>{
            'enabled': true,
            'concurrency': -1,
            'xudpConcurrency': 8,
            'xudpProxyUDP443': 'skip',
          },
        }),
        'settings',
      );

      expect(settings['multiplex'], <String, Object?>{
        'maxInnerConns': 0,
        'xudpMaxInnerConns': 8,
        'xudpProxyUDP443': 'skip',
      });
    });

    test('kept under the names before December 2026 takes the new ones', () {
      final settings = readObject(
        _migrated(<String, Object?>{
          'protocol': 'vless',
          'settings': <String, Object?>{
            'address': 'vpn.example.org',
            'multiplex': <String, Object?>{
              'concurrency': 4,
              'xudpConcurrency': 16,
              'xudpMaxInnerConns': 2,
              'xudpProxyUDP443': 'skip',
            },
          },
        }),
        'settings',
      );

      expect(settings['multiplex'], <String, Object?>{
        'maxInnerConns': 4,
        'xudpMaxInnerConns': 2,
        'xudpProxyUDP443': 'skip',
      });
    });

    for (final (what, outbound) in <(String, Map<String, Object?>)>[
      (
        'switched off',
        <String, Object?>{
          'protocol': 'vless',
          'settings': <String, Object?>{'address': 'vpn.example.org'},
          'mux': <String, Object?>{'enabled': false, 'concurrency': 8},
        },
      ),
      (
        'on Trojan, which takes none',
        <String, Object?>{
          'protocol': 'trojan',
          'settings': <String, Object?>{'address': 'vpn.example.org'},
          'mux': <String, Object?>{'enabled': true},
        },
      ),
    ]) {
      test('$what is dropped', () {
        final migrated = _migrated(outbound);

        expect(migrated, isNot(contains('mux')));
        expect(readObject(migrated, 'settings'), isNot(contains('multiplex')));
      });
    }

    test('goes back on top for the original', () {
      final legacy = <String, Object?>{
        'outbounds': <Object?>[
          <String, Object?>{
            'protocol': 'vless',
            'settings': <String, Object?>{
              'vnext': <Object?>[
                <String, Object?>{
                  'address': 'vpn.example.org',
                  'port': 443,
                  'users': <Object?>[
                    <String, Object?>{'id': 'a'},
                  ],
                },
              ],
            },
            'mux': <String, Object?>{
              'enabled': true,
              'concurrency': 4,
              'xudpConcurrency': 0,
            },
          },
        ],
      };

      expect(withLegacyProxies(withCurrentProxies(legacy)), legacy);
    });
  });
}
