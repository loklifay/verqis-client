import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/traffic/site_list_codec.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

SiteListImport _read(String text) {
  final decoded = decodeSiteList(text, direction: RuleDirection.bypass);
  return (decoded as Success<SiteListImport>).value;
}

SiteListImport _readLines(String text) {
  final decoded = decodeSiteLines(text, direction: RuleDirection.bypass);
  return (decoded as Success<SiteListImport>).value;
}

List<Map<String, Object?>> _written(
  List<TrafficRule> rules, {
  Map<String, List<String>> resolved = const {},
}) => [
  for (final entry
      in jsonDecode(encodeSiteList(rules, resolved: resolved).json) as List)
    entry as Map<String, Object?>,
];

Future<SiteListImport> _readAny(String text) async {
  final decoded = await readSiteList(text, direction: RuleDirection.bypass);
  return (decoded as Success<SiteListImport>).value;
}

void main() {
  group('reading a plain list', () {
    test('a line is the kind of rule its text says it is', () {
      final read = _readLines('''
example.ru
203.0.113.7
203.0.113.0/24
*.ru
.example.com
''');

      expect(read.skipped, 0);
      expect(read.rules.map((rule) => (rule.kind, rule.displayValue)), [
        (RuleKind.zone, 'example.ru'),
        (RuleKind.ip, '203.0.113.7/32'),
        (RuleKind.ip, '203.0.113.0/24'),
        (RuleKind.zone, 'ru'),
        (RuleKind.zone, 'example.com'),
      ]);
    });

    test('comments and blank lines are not entries', () {
      final read = _readLines('''
# a list of something

example.ru  # the one site
// another comment
''');

      expect(read.rules.single.value, 'example.ru');
      expect(read.skipped, 0);
    });

    test('a URL names its host, and its slashes are no comment', () {
      final read = _readLines('https://example.com/path\nhttp://b.example\n');

      expect(read.rules.map((rule) => rule.value), [
        'example.com',
        'b.example',
      ]);
      expect(read.skipped, 0);
    });

    test('a line that is no kind of site is counted, not refused', () {
      final read = _readLines('example.ru\nnot a site\n');

      expect(read.rules.single.value, 'example.ru');
      expect(read.skipped, 1);
    });

    test('a broken address is skipped rather than kept as a name', () {
      final read = _readLines('203.0.113.0/24\n203.0.113.0/33\n300.1.1.1\n');

      expect(read.rules.single.value, '203.0.113.0/24');
      expect(read.skipped, 2);
    });

    test('the same site twice collapses into one rule', () {
      final read = _readLines('example.ru\nexample.ru\n');

      expect(read.rules, hasLength(1));
    });

    test('a hosts line is its sites, not the address they are sunk to', () {
      final read = _readLines('''
0.0.0.0 miner.example
127.0.0.1 ads.example tracker.example
::1 beacon.example
''');

      expect(read.skipped, 0);
      expect(read.rules.map((rule) => (rule.kind, rule.displayValue)), [
        (RuleKind.domain, 'miner.example'),
        (RuleKind.domain, 'ads.example'),
        (RuleKind.domain, 'tracker.example'),
        (RuleKind.domain, 'beacon.example'),
      ]);
    });

    test('a hosts line naming nothing usable is one skipped entry', () {
      final read = _readLines('127.0.0.1 localhost\n');

      expect(read.rules, isEmpty);
      expect(read.skipped, 1);
    });

    test('the direction is the one the caller asked for', () {
      final decoded = decodeSiteLines(
        'example.ru',
        direction: RuleDirection.tunnel,
      );

      expect(
        (decoded as Success<SiteListImport>).value.rules.single.direction,
        RuleDirection.tunnel,
      );
    });
  });

  group('reading whichever format the file is in', () {
    test('a JSON array is read as the original writes it', () async {
      final decoded = await readSiteList(
        '[{"hostname": "example.ru", "ips": ["203.0.113.7"]}]',
        direction: RuleDirection.bypass,
      );

      final read = (decoded as Success<SiteListImport>).value;
      expect(read.rules.single.value, 'example.ru');
    });

    test('anything else is read line by line', () async {
      final decoded = await readSiteList(
        'example.ru\n203.0.113.7\n',
        direction: RuleDirection.bypass,
      );

      final read = (decoded as Success<SiteListImport>).value;
      expect(read.rules, hasLength(2));
    });

    test('a list too big for the UI isolate is read all the same', () async {
      final lines = [
        for (var index = 0; index < 4000; index++)
          '10.${index ~/ 256}.${index % 256}.0/24',
      ];

      final decoded = await readSiteList(
        lines.join('\n'),
        direction: RuleDirection.bypass,
      );

      final read = (decoded as Success<SiteListImport>).value;
      expect(read.rules, hasLength(lines.length));
      expect(read.skipped, 0);
    });
  });

  group('reading a site list', () {
    /// Older builds wrote one address into `ip` and nothing into `ips`.
    test('a name is read past the addresses the file carries', () {
      final read = _read('''
[
  {"hostname": "example.ru", "ips": ["203.0.113.7", "203.0.113.8"]},
  {"hostname": "example.org", "ip": "203.0.113.9"}
]
''');

      expect(read.skipped, 0);
      expect(read.rules.map((rule) => rule.kind), [
        RuleKind.zone,
        RuleKind.zone,
      ]);
      expect(read.rules.map((rule) => rule.value), [
        'example.ru',
        'example.org',
      ]);
      expect(encodeSiteList(read.rules).json, isNot(contains('203.0.113')));
    });

    test('an address in the hostname field is a rule about an address', () {
      final read = _read('[{"hostname": "203.0.113.0/24"}]');

      expect(read.rules.single.kind, RuleKind.ip);
      expect(read.rules.single.value, '203.0.113.0/24');
    });

    test('a bare address gets the prefix the rest of the port expects', () {
      final read = _read('[{"hostname": "203.0.113.7"}]');

      expect(read.rules.single.value, '203.0.113.7/32');
    });

    test('rules point the way the caller asked', () {
      final decoded = decodeSiteList(
        '[{"hostname": "example.ru"}]',
        direction: RuleDirection.tunnel,
      );

      expect(
        (decoded as Success<SiteListImport>).value.rules.single.direction,
        RuleDirection.tunnel,
      );
    });

    test('an entry that is not a site is counted, not refused', () {
      final read = _read('''
[
  {"hostname": "example.ru"},
  {"hostname": "not a host"},
  {"hostname": ""},
  {"nothing": true},
  "a string"
]
''');

      expect(read.rules.single.value, 'example.ru');
      expect(read.skipped, 4);
    });

    test('two entries about one site collapse into one rule', () {
      final read = _read('''
[
  {"hostname": "example.ru", "ips": ["203.0.113.7"]},
  {"hostname": "example.ru", "ips": ["203.0.113.9"]}
]
''');

      expect(read.rules, hasLength(1));
    });

    test('a name is stored as punycode, whatever it was typed as', () {
      final read = _read('[{"hostname": "пример.рф"}]');

      expect(read.rules.single.value, startsWith('xn--'));
      expect(read.rules.single.displayValue, 'пример.рф');
    });

    test('a document that is not an array is malformed', () {
      expect(
        decodeSiteList(
          '{"hostname": "example.ru"}',
          direction: RuleDirection.bypass,
        ),
        isA<Failure<SiteListImport>>().having(
          (result) => result.failure,
          'failure',
          const ConfigFailure(ConfigFailureReason.malformed),
        ),
      );
    });

    test('text that is not JSON at all is malformed', () {
      expect(
        decodeSiteList('example.ru', direction: RuleDirection.bypass),
        isA<Failure<SiteListImport>>(),
      );
    });

    test('an empty array reads as no rules and no losses', () {
      final read = _read('[]');

      expect(read.rules, isEmpty);
      expect(read.skipped, 0);
    });
  });

  group('writing a site list', () {
    test('a name carries what it resolved to and the legacy field', () {
      final entries = _written(
        const [
          TrafficRule(
            kind: RuleKind.domain,
            value: 'example.ru',
            direction: RuleDirection.bypass,
          ),
        ],
        resolved: const {
          'example.ru': ['203.0.113.7', '203.0.113.8'],
        },
      );

      expect(entries.single['hostname'], 'example.ru');
      expect(entries.single['ips'], ['203.0.113.7', '203.0.113.8']);
      expect(entries.single['ip'], '203.0.113.7');
    });

    test(
      'a rule held to a protocol is left out, the original would widen it',
      () {
        final entries = _written([
          TrafficRule(
            kind: RuleKind.domain,
            value: 'example.ru',
            direction: RuleDirection.block,
            flow: FlowCondition.of(network: RuleNetwork.udp),
          ),
          const TrafficRule(
            kind: RuleKind.domain,
            value: 'example.org',
            direction: RuleDirection.bypass,
          ),
        ]);

        expect(
          [for (final entry in entries) entry['hostname']],
          ['example.org'],
        );
      },
    );

    test('a name with nothing resolved yet writes an empty legacy field', () {
      final entries = _written(const [
        TrafficRule(
          kind: RuleKind.domain,
          value: 'example.ru',
          direction: RuleDirection.bypass,
        ),
      ]);

      expect(entries.single['ips'], isEmpty);
      expect(entries.single['ip'], '');
    });

    /// The port stores one address as `/32`, the original writes it bare.
    test('a whole-address prefix comes off, a real subnet stays', () {
      final entries = _written(const [
        TrafficRule(
          kind: RuleKind.ip,
          value: '203.0.113.7/32',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.ip,
          value: '203.0.113.0/24',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.ip,
          value: '2001:db8::1/128',
          direction: RuleDirection.bypass,
        ),
      ]);

      expect(entries[0]['hostname'], '203.0.113.7');
      expect(entries[0]['ips'], ['203.0.113.7']);
      expect(entries[1]['hostname'], '203.0.113.0/24');
      expect(entries[2]['hostname'], '2001:db8::1');
    });

    test('a zone goes as its own name, the one the original resolves', () {
      final entries = _written(
        const [
          TrafficRule(
            kind: RuleKind.zone,
            value: 'example.ru',
            direction: RuleDirection.bypass,
          ),
        ],
        resolved: const {
          'example.ru': ['203.0.113.7'],
        },
      );

      expect(entries.single['hostname'], 'example.ru');
      expect(entries.single['ips'], ['203.0.113.7']);
    });

    test('a dotless zone, a country and a category have no place in it', () {
      final written = encodeSiteList(const [
        TrafficRule(
          kind: RuleKind.domain,
          value: 'example.ru',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.zone,
          value: 'ru',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.geoip,
          value: 'ru',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.geosite,
          value: 'category-ads-all',
          direction: RuleDirection.bypass,
        ),
      ]);

      expect(written.written, 1);
      expect(written.skipped, 3);
    });

    /// The file has no «off».
    test('a switched-off rule goes in and is counted', () {
      final written = encodeSiteList(const [
        TrafficRule(
          kind: RuleKind.domain,
          value: 'example.ru',
          direction: RuleDirection.bypass,
          enabled: false,
        ),
        TrafficRule(
          kind: RuleKind.domain,
          value: 'example.com',
          direction: RuleDirection.bypass,
        ),
      ]);

      expect(written.written, 2);
      expect(written.disabled, 1);
      expect(written.skipped, 0);
    });

    test('nothing writable at all still writes a document', () {
      final written = encodeSiteList(const [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'ru',
          direction: RuleDirection.bypass,
        ),
      ]);

      expect(written.written, 0);
      expect(jsonDecode(written.json), isEmpty);
    });
  });

  test('a list this port wrote reads back as the rules it came from', () {
    const rules = [
      TrafficRule(
        kind: RuleKind.zone,
        value: 'example.ru',
        direction: RuleDirection.bypass,
      ),
      TrafficRule(
        kind: RuleKind.ip,
        value: '203.0.113.0/24',
        direction: RuleDirection.bypass,
      ),
    ];

    final read = _read(
      encodeSiteList(
        rules,
        resolved: const {
          'example.ru': ['203.0.113.7'],
        },
      ).json,
    );

    expect(read.skipped, 0);
    expect(read.rules, rules);
    expect(
      read.rules.every((rule) => rule.enabled),
      isTrue,
      reason: 'the format carries no switch, so everything reads as on',
    );
  });

  group('reading an AdBlock list', () {
    const String gfwSample = '''
[AutoProxy 0.2.9]
! a comment nobody reads
||example.com^
||ads.example.org/banner
@@||intranet.example.com
|https://plain.example.net/path
.zone.example
/^r[0-9]+\\.pattern\\.example\$/
example.co.uk/search?q=
||wild.*.example
''';

    test('every line becomes the rule its syntax names', () async {
      final read = await _readAny(gfwSample);

      expect(read.rules.map((rule) => (rule.kind, rule.displayValue)), [
        (RuleKind.zone, 'example.com'),
        (RuleKind.zone, 'ads.example.org'),
        (RuleKind.zone, 'intranet.example.com'),
        (RuleKind.domain, 'plain.example.net'),
        (RuleKind.zone, 'zone.example'),
        (RuleKind.regex, r'^r[0-9]+\.pattern\.example$'),
        (RuleKind.domain, 'example.co.uk'),
      ]);
      expect(read.skipped, 1);
    });

    /// `@@` points the other way from the list it is in.
    test('an exception points the other way', () async {
      final read = await _readAny(gfwSample);
      final exception = read.rules.firstWhere(
        (rule) => rule.value == 'intranet.example.com',
      );

      expect(exception.direction, RuleDirection.tunnel);
      expect(
        read.rules
            .where((rule) => rule.value == 'example.com')
            .single
            .direction,
        RuleDirection.bypass,
      );
    });

    /// The public lists travel base64-encoded and say so nowhere.
    test('a list that arrived base64-encoded is unpacked first', () async {
      final packed = base64.encode(utf8.encode(gfwSample));
      final read = await _readAny(packed);

      expect(read.rules.length, 7);
      expect(read.rules.first.value, 'example.com');
    });

    /// The original's export opens with `[`, and so does many an AdBlock list.
    test('a bracket alone does not make it an AdBlock list', () async {
      final read = await _readAny(
        '[{"hostname": "example.ru", "ips": ["203.0.113.7"], "ip": ""}]',
      );

      expect(read.rules.single.kind, RuleKind.zone);
      expect(read.rules.single.value, 'example.ru');
    });

    test('a plain list is still read as one', () async {
      final read = await _readAny('example.ru\n*.zone.example\n');

      expect(read.rules.map((rule) => rule.kind), [
        RuleKind.zone,
        RuleKind.zone,
      ]);
    });
  });
}
