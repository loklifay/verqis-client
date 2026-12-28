import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/xray_balancer.dart';

Map<String, Object?> _balanced({
  Map<String, Object?>? observatory,
  Map<String, Object?>? burstObservatory,
}) => <String, Object?>{
  'remarks': 'Auto',
  'outbounds': <Object?>[
    <String, Object?>{'tag': 'cand-01', 'protocol': 'vless'},
    <String, Object?>{'tag': 'cand-02', 'protocol': 'vless'},
    <String, Object?>{'tag': 'direct', 'protocol': 'freedom'},
  ],
  'routing': <String, Object?>{
    'domainStrategy': 'IPIfNonMatch',
    'balancers': <Object?>[
      <String, Object?>{
        'tag': 'unused',
        'selector': <Object?>['cand-02'],
      },
      <String, Object?>{
        'tag': 'auto',
        'selector': <Object?>['cand-01', 'cand-02'],
        'fallbackTag': 'cand-01',
        'strategy': <String, Object?>{'type': 'leastLoad'},
      },
    ],
    'rules': <Object?>[
      <String, Object?>{
        'protocol': <Object?>['bittorrent'],
        'outboundTag': 'direct',
      },
      <String, Object?>{
        'domain': <Object?>['domain:2ip.ru'],
        'balancerTag': 'auto',
      },
    ],
  },
  'observatory': ?observatory,
  'burstObservatory': ?burstObservatory,
};

void main() {
  group('a document that picks among servers', () {
    test('sends everything to the balancer a rule names', () {
      final document = withBalancerOnly(_balanced());

      expect(xrayBalancerTagOf(_balanced()), 'auto');
      expect(document['routing'], {
        'balancers': [
          {
            'tag': 'auto',
            'selector': ['cand-01', 'cand-02'],
            'fallbackTag': 'cand-01',
            'strategy': {'type': 'leastLoad'},
          },
        ],
        'rules': [
          {'network': 'tcp,udp', 'balancerTag': 'auto'},
        ],
      });
      expect(document['outbounds'], _balanced()['outbounds']);
      expect(document['remarks'], 'Auto');
    });

    test('without a rule takes the first balancer', () {
      final document = _balanced();
      final routing = readObject(document, 'routing');

      expect(
        xrayBalancerTagOf({
          ...document,
          'routing': {...routing, 'rules': const <Object?>[]},
        }),
        'unused',
      );
    });

    test('measures no more often than once a minute', () {
      final document = withBalancerOnly(
        _balanced(
          observatory: {'probeInterval': '10s', 'probeUrl': 'https://a/'},
          burstObservatory: {
            'pingConfig': {'interval': '1m30s', 'timeout': '5s'},
          },
        ),
      );

      expect(document['observatory'], {
        'probeInterval': '60s',
        'probeUrl': 'https://a/',
      });
      expect(document['burstObservatory'], {
        'pingConfig': {'interval': '1m30s', 'timeout': '5s'},
      });
    });
  });

  group('a balancer without a pick', () {
    Map<String, Object?> document({
      required List<Object?> outbounds,
      required Map<String, Object?> balancer,
    }) => <String, Object?>{
      'outbounds': outbounds,
      'routing': <String, Object?>{
        'balancers': <Object?>[
          <String, Object?>{'tag': 'auto', ...balancer},
        ],
      },
    };
    const direct = {'tag': 'direct', 'protocol': 'freedom'};
    const block = {'tag': 'block', 'protocol': 'blackhole'};
    const first = {'tag': 'cand-01', 'protocol': 'vless'};
    const second = {'tag': 'cand-02', 'protocol': 'vless'};

    Map<String, Object?> balancerOf(Map<String, Object?> document) =>
        readObjectList(readObject(document, 'routing'), 'balancers').single;

    test('has a server first, where the core looks without a fallback', () {
      final fixed = withBalancerInTunnel(
        document(
          outbounds: [direct, first, second],
          balancer: {
            'selector': ['cand-'],
          },
        ),
      );

      expect(fixed['outbounds'], [first, direct, second]);
      expect(balancerOf(fixed), {
        'tag': 'auto',
        'selector': ['cand-01', 'cand-02'],
      });
    });

    test('falls back to a server, and to a block only as written', () {
      Object? fallbackOf(String tag) => balancerOf(
        withBalancerInTunnel(
          document(
            outbounds: [first, second, direct, block],
            balancer: {
              'selector': ['cand-'],
              'fallbackTag': tag,
            },
          ),
        ),
      )['fallbackTag'];

      expect(fallbackOf('direct'), 'cand-01');
      expect(fallbackOf('cand-02'), 'cand-02');
      expect(fallbackOf('block'), 'block');
    });

    test('never picks the direct outbound its prefix covers', () {
      final fixed = withBalancerInTunnel(
        document(
          outbounds: [first, direct],
          balancer: {
            'selector': [''],
          },
        ),
      );

      expect(balancerOf(fixed)['selector'], ['cand-01']);
      expect(
        xrayBalancerCandidates(
          document(
            outbounds: [first, direct],
            balancer: {
              'selector': ['cand-'],
              'fallbackTag': 'direct',
            },
          ),
        ),
        [first],
      );
    });
  });

  test('a document without a balancer loses only an observatory', () {
    final document = <String, Object?>{
      'outbounds': <Object?>[
        <String, Object?>{'protocol': 'vless'},
      ],
      'routing': <String, Object?>{'rules': <Object?>[]},
      'observatory': <String, Object?>{'probeInterval': '10s'},
    };

    expect(xrayBalancerTagOf(document), isNull);
    expect(withBalancerOnly(document), {
      'outbounds': document['outbounds'],
      'routing': document['routing'],
    });
  });

  test('durations are read as Go writes them', () {
    expect(goDuration('90s'), const Duration(seconds: 90));
    expect(goDuration('1m30s'), const Duration(seconds: 90));
    expect(goDuration('1.5h'), const Duration(minutes: 90));
    expect(goDuration('250ms'), const Duration(milliseconds: 250));
    expect(goDuration('10'), isNull);
    expect(goDuration('5x'), isNull);
    expect(goDuration(''), isNull);
  });
}
