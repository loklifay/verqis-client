import 'dart:convert';

import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/saved_xray_sets.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the original writes for «XHTTP TLS», with its port, subnet and
/// version beside the knobs.
const String _originalFile = '''
{
  "id": "4f1c2b8e-1111-4222-8333-944455556666",
  "displayName": "XHTTP TLS",
  "createdAt": "2026-10-13T12:00:00",
  "serverConfig": {
    "port": "8443",
    "subnet_address": "10.33.0.0",
    "site": "cdn.example.com",
    "xray_settings_version": 2,
    "xray_security": "tls",
    "xray_flow": "",
    "xray_fingerprint": "firefox",
    "xray_transport": "xhttp",
    "xhttp": {
      "xhttp_mode": "Packet-up",
      "xhttp_path": "/api",
      "xhttp_disable_grpc": false,
      "xmux": {"xmux_enabled": false, "xmux_max_concurrency_min": "16"},
      "xPadding": {"xpadding_bytes_max": "512"}
    },
    "mkcp": {"mkcp_tti": "20"}
  }
}
''';

SavedXraySet _set(Map<String, Object?> settings) => SavedXraySet.of(
  name: 'set',
  settings: settings,
  createdAt: DateTime.utc(2026, 10, 17),
);

void main() {
  group('what a set takes from the form', () {
    test('the port and the key switches stay with their server', () {
      final set = _set({
        ConfigKeys.port: '443',
        XraySettingKeys.transport: 'xhttp',
        XraySettingKeys.mldsa65: true,
        XraySettingKeys.vlessEncryption: true,
        XraySettingKeys.fingerprint: 'safari',
      });

      expect(set.settings, {XraySettingKeys.transport: 'xhttp'});
    });

    test('an empty flow is kept: it is the original\'s «no flow»', () {
      final set = _set({XraySettingKeys.flow: ''});

      expect(set.settings, {XraySettingKeys.flow: ''});
    });
  });

  group('the original\'s file', () {
    final imported = switch (decodeXraySetFile(_originalFile)) {
      Success(:final value) => value,
      Failure() => throw StateError('the file did not read'),
    };

    test('nested knobs come back flat, under the keys the form uses', () {
      final settings = imported.set.settings;

      expect(settings[XraySettingKeys.transport], 'xhttp');
      expect(settings[XraySettingKeys.xhttpPath], '/api');
      expect(settings[XraySettingKeys.xhttpDisableGrpc], false);
      expect(settings[XraySettingKeys.xmuxMaxConcurrencyMin], '16');
      expect(settings[XraySettingKeys.xPaddingBytesMax], '512');
      expect(settings[XraySettingKeys.mkcpTti], '20');
      expect(imported.set.name, 'XHTTP TLS');
    });

    test('what a set does not carry is named back', () {
      expect(imported.leftOut, ['port', 'subnet_address', 'xray_fingerprint']);
    });

    test('written back, it nests the way the original reads it', () {
      final written =
          jsonDecode(encodeXraySetFile(imported.set)) as Map<String, Object?>;
      final config = written['serverConfig']! as Map<String, Object?>;
      final xhttp = config['xhttp']! as Map<String, Object?>;

      expect(written['displayName'], 'XHTTP TLS');
      expect(config['xray_settings_version'], 2);
      expect((xhttp['xmux']! as Map)['xmux_max_concurrency_min'], '16');
      expect((config['mkcp']! as Map)['mkcp_tti'], '20');
      expect(config.containsKey(XraySettingKeys.xhttpPath), isFalse);
    });

    test('every knob of a group goes under its own heading', () {
      for (final (keys, heading) in [
        (XraySettingKeys.xhttpFineTuning, null),
        (XraySettingKeys.xPaddingKeys, 'xPadding'),
        (XraySettingKeys.xmuxKeys, 'xmux'),
      ]) {
        for (final key in keys) {
          final config = _set({key: '1'}).toJson()['serverConfig'];

          expect(config, {
            'xray_settings_version': 2,
            'xhttp': heading == null
                ? {key: '1'}
                : {
                    heading: {key: '1'},
                  },
          }, reason: key);
        }
      }
    });

    test('a file that is not a set is refused', () {
      expect(decodeXraySetFile('{"serverConfig": {}}'), isA<Failure<void>>());
      expect(decodeXraySetFile('[1, 2]'), isA<Failure<void>>());
      expect(decodeXraySetFile('not json'), isA<Failure<void>>());
    });
  });

  group('what applying a set would change', () {
    test('a knob the set lacks counts as returning to its default', () {
      final changes = xraySetChanges({
        XraySettingKeys.transport: 'xhttp',
        XraySettingKeys.xhttpPath: '/old',
      }, _set({XraySettingKeys.transport: 'xhttp'}));

      expect(changes, [(key: XraySettingKeys.xhttpPath, from: '/old', to: '')]);
    });

    test('a switch is compared by what it means, not how it is written', () {
      final changes = xraySetChanges({
        XraySettingKeys.xmuxEnabled: 'true',
      }, _set({XraySettingKeys.xmuxEnabled: true}));

      expect(changes, isEmpty);
    });

    test('filling the form leaves the port and the key switches alone', () {
      final filled = withXraySet({
        ConfigKeys.port: '8443',
        XraySettingKeys.vlessEncryption: true,
        XraySettingKeys.xhttpPath: '/old',
      }, _set({XraySettingKeys.transport: 'mkcp'}));

      expect(filled, {
        ConfigKeys.port: '8443',
        XraySettingKeys.vlessEncryption: true,
        XraySettingKeys.transport: 'mkcp',
      });
    });
  });

  group('the list', () {
    test('a set saved again under its id replaces itself, newest first', () {
      final first = _set({XraySettingKeys.transport: 'raw'});
      final second = _set({XraySettingKeys.transport: 'xhttp'});
      final renamed = SavedXraySet(
        id: first.id,
        name: 'renamed',
        createdAt: first.createdAt,
        settings: first.settings,
      );

      final kept = SavedXraySets.empty
          .saved(first)
          .saved(second)
          .saved(renamed);

      expect([for (final set in kept.sets) set.name], ['renamed', 'set']);
    });

    test('it survives the store as it was', () {
      final kept = SavedXraySets.empty.saved(
        _set({XraySettingKeys.security: 'reality'}),
      );

      final read = SavedXraySets.fromJson(
        jsonDecode(jsonEncode(kept.toJson())),
      );

      expect(read.sets.single.id, kept.sets.single.id);
      expect(read.sets.single.settings, kept.sets.single.settings);
    });
  });
}
