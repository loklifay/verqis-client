// What the patched core builds, checked against its tables by
// `xray_core_patch.dart` and rendered for the import screen.
//
//   dart run tool/xray_registry.dart [--check]

import 'dart:io';

import 'script_support.dart';

const String dartTarget = 'lib/data/config/xray_registry.dart';

class XrayFeature {
  const XrayFeature(this.package, {required this.names});

  final String package;

  final List<String> names;
}

/// One unregistered inbound fails the whole document.
const List<XrayFeature> inboundFeatures = <XrayFeature>[
  XrayFeature('proxy/socks', names: <String>['socks']),
  XrayFeature('proxy/http', names: <String>['http']),
  XrayFeature('proxy/dokodemo', names: <String>['dokodemo-door']),
  XrayFeature('proxy/vless/inbound', names: <String>['vless']),
  XrayFeature('proxy/vmess/inbound', names: <String>['vmess']),
  XrayFeature('proxy/trojan', names: <String>['trojan']),
  XrayFeature('proxy/shadowsocks', names: <String>['shadowsocks']),
  XrayFeature('proxy/hysteria', names: <String>['hysteria']),
  XrayFeature('proxy/shadowsocks_2022', names: <String>['shadowsocks']),
  XrayFeature('proxy/masque', names: <String>['masque']),
];

const List<XrayFeature> outboundFeatures = <XrayFeature>[
  XrayFeature('proxy/vless/outbound', names: <String>['vless']),
  XrayFeature('proxy/vmess/outbound', names: <String>['vmess']),
  XrayFeature('proxy/trojan', names: <String>['trojan']),
  XrayFeature('proxy/shadowsocks', names: <String>['shadowsocks']),
  XrayFeature('proxy/socks', names: <String>['socks']),
  XrayFeature('proxy/http', names: <String>['http']),
  // `infra/conf` builds a `blackhole` as a `freedom` that blocks everything.
  XrayFeature('proxy/freedom', names: <String>['freedom', 'blackhole']),
  XrayFeature('proxy/dns', names: <String>['dns']),
  XrayFeature('proxy/loopback', names: <String>['loopback']),
  XrayFeature('proxy/hysteria', names: <String>['hysteria']),
  XrayFeature('proxy/shadowsocks_2022', names: <String>['shadowsocks']),
  XrayFeature('proxy/masque', names: <String>['masque']),
];

const List<XrayFeature> transportFeatures = <XrayFeature>[
  XrayFeature('transport/internet/raw', names: <String>['raw', 'tcp']),
  XrayFeature('transport/internet/kcp', names: <String>['kcp', 'mkcp']),
  XrayFeature(
    'transport/internet/websocket',
    names: <String>['ws', 'websocket'],
  ),
  XrayFeature('transport/internet/grpc', names: <String>['grpc']),
  XrayFeature('transport/internet/httpupgrade', names: <String>['httpupgrade']),
  XrayFeature(
    'transport/internet/splithttp',
    names: <String>['xhttp', 'splithttp'],
  ),
  XrayFeature('transport/internet/hysteria', names: <String>['hysteria']),
  XrayFeature('transport/internet/masque', names: <String>['masque']),
  XrayFeature('transport/internet/xdrive', names: <String>['xdrive']),
];

/// `none` registers nothing but must still be accepted.
const List<XrayFeature> securityFeatures = <XrayFeature>[
  XrayFeature('transport/internet/tls', names: <String>['tls']),
  XrayFeature('transport/internet/reality', names: <String>['reality']),
];

const List<String> bareSecurities = <String>['none'];

/// The patched `infra/conf` drops the first two silently. The core itself
/// refuses `reverse`.
const Map<String, String> unsupportedSections = <String, String>{
  'api': 'the gRPC control API',
  'metrics': 'the metrics endpoint',
  'reverse': 'reverse proxying',
};

/// Kept apart from unknown names: rebuilding cannot bring these back.
const Map<String, String> removedUpstream = <String, String>{
  'h2': 'HTTP transport',
  'h3': 'HTTP transport',
  'http': 'HTTP transport',
  'quic': 'QUIC transport',
  'allowInsecure': 'TLS without certificate checks',
  'kcpSettings.seed': 'mKCP encryption, now a finalmask',
  'kcpSettings.header': 'mKCP headers, now a finalmask',
  'reverse': 'the reverse proxy section, now VLESS Reverse',
};

List<XrayFeature> get _allFeatures => <XrayFeature>[
  ...inboundFeatures,
  ...outboundFeatures,
  ...transportFeatures,
  ...securityFeatures,
];

Future<void> main(List<String> arguments) async {
  if (arguments.length > 1 ||
      (arguments.isNotEmpty && arguments.single != '--check')) {
    fail('Usage: dart run tool/xray_registry.dart [--check]');
  }
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }
  final bool checking = arguments.isNotEmpty;

  final String dartSource = await _formatted(renderDart());

  final File dart = File(dartTarget);

  if (checking) {
    _compare(dart, dartSource);
    stdout.writeln(
      'The XRay registry is up to date — '
      '${_allFeatures.length} features named',
    );
    return;
  }

  dart.writeAsStringSync(dartSource);
  stdout.writeln(dartTarget);
}

void _compare(File file, String expected) {
  final String current = file.existsSync() ? file.readAsStringSync() : '';
  if (current == expected) return;
  fail('${file.path} is out of date. Run: dart run tool/xray_registry.dart');
}

String renderDart() {
  String set(String name, Iterable<String> values, String comment) {
    final List<String> sorted = values.toSet().toList()..sort();
    final String entries = sorted.map((value) => "'$value'").join(', ');
    return '$comment\nconst Set<String> $name = <String>{$entries};\n';
  }

  Iterable<String> names(List<XrayFeature> features) =>
      features.expand((feature) => feature.names);

  final String reasons = unsupportedSections.entries
      .map((entry) => "  '${entry.key}': '${entry.value}',")
      .join('\n');
  final String removed = removedUpstream.entries
      .map((entry) => "  '${entry.key}': '${entry.value}',")
      .join('\n');

  return '''
// Generated by tool/xray_registry.dart. Do not edit.
//
// What the engine in this build registers. The import screen reads it to
// answer a question the core would otherwise answer half a minute later, from
// inside the tunnel service, in English and in its own words.

${set('xrayInboundProtocols', names(inboundFeatures), '/// `protocol` of an inbound this build can run.')}
${set('xrayOutboundProtocols', names(outboundFeatures), '/// `protocol` of an outbound this build can run.')}
${set('xrayNetworks', names(transportFeatures), '/// `streamSettings.network`, under every spelling `infra/conf` accepts.')}
${set('xraySecurities', <String>[...names(securityFeatures), ...bareSecurities], '/// `streamSettings.security`. The empty string means the same as `none`.')}
/// Sections whose feature this build does not register, and what each one is.
const Map<String, String> xrayUnsupportedSections = <String, String>{
$reasons
};

/// Names xray-core itself removed. Rebuilding with a longer list would not
/// bring them back, which is why they are told apart from the rest.
const Map<String, String> xrayRemovedUpstream = <String, String>{
$removed
};
''';
}

Future<String> _formatted(String source) async {
  final Directory scratch = await Directory.systemTemp.createTemp('xrayreg');
  try {
    final File file = File('${scratch.path}/registry.dart')
      ..writeAsStringSync(source);
    final ProcessResult result = await Process.run('dart', <String>[
      'format',
      file.path,
    ], runInShell: true);
    if (result.exitCode != 0) {
      fail('dart format failed: ${result.stderr}');
    }
    return file.readAsStringSync();
  } finally {
    scratch.deleteSync(recursive: true);
  }
}
