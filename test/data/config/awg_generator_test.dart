import 'dart:math';

import 'package:verqis_client/data/config/awg_generator.dart';
import 'package:verqis_client/data/config/awg_mimicry.dart';
import 'package:verqis_client/data/config/awg_settings.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

int _low(String range) => int.parse(range.split('-').first);
int _high(String range) => int.parse(range.split('-').last);

void main() {
  group('what a preset generates', () {
    test('the standard one is the original, value for value', () async {
      final settings = await generateAwgObfuscation(
        const AwgGenerationRequest(),
        random: Random(4),
      );

      expect(settings[ConfigKeys.junkPacketMinSize], '10');
      expect(settings[ConfigKeys.junkPacketMaxSize], '50');
      expect(settings[ConfigKeys.initPacketMagicHeader], '1');
      expect(settings[ConfigKeys.transportPacketMagicHeader], '4');
      expect(settings[ConfigKeys.transportPacketJunkSize], '12');
      expect(settings[ConfigKeys.contentPaddingAddition], '10-100');
      expect(settings[ConfigKeys.rekeyAfterTime], '100-120');
      expect(settings[ConfigKeys.randomTrailers], 'on');
      expect(settings[ConfigKeys.disableCookies], 'on');
      expect(settings.containsKey(ConfigKeys.specialJunk1), isFalse);
    });

    test('every preset passes the validation the wizard runs', () async {
      for (final preset in AwgPreset.values) {
        for (var seed = 0; seed < 20; seed++) {
          final settings = await generateAwgObfuscation(
            AwgGenerationRequest(preset: preset, mimicry: AwgMimicry.dnsQuery),
            random: Random(seed),
          );

          expect(
            validateAwgSettings(settings),
            isEmpty,
            reason: '${preset.wireName}, seed $seed',
          );
        }
      }
    });

    test(
      'a key lives longer than the rekey that should have replaced it',
      () async {
        for (final preset in AwgPreset.values) {
          final settings = await generateAwgObfuscation(
            AwgGenerationRequest(preset: preset),
            random: Random(2),
          );

          expect(
            _high(settings[ConfigKeys.rekeyAfterTime]! as String),
            lessThan(_low(settings[ConfigKeys.rejectAfterTime]! as String)),
            reason: preset.wireName,
          );
        }
      },
    );

    test('no preset is warned about', () async {
      for (final preset in AwgPreset.values) {
        for (var seed = 0; seed < 10; seed++) {
          expect(
            warnAboutAwgSettings(
              await generateAwgObfuscation(
                AwgGenerationRequest(preset: preset),
                random: Random(seed),
              ),
            ),
            isEmpty,
            reason: '${preset.wireName}, seed $seed',
          );
        }
      }
    });

    test('the fast one pads nothing and trails nothing', () async {
      final settings = await generateAwgObfuscation(
        const AwgGenerationRequest(preset: AwgPreset.speed),
        random: Random(4),
      );

      expect(settings.containsKey(ConfigKeys.contentPaddingAddition), isFalse);
      expect(settings.containsKey(ConfigKeys.randomTrailers), isFalse);
      expect(awgVersionOf(settings), AwgVersion.v3);
    });

    test(
      'no handshake is as long as a transport packet padded to sixteen',
      () async {
        for (final request in const [
          AwgGenerationRequest(preset: AwgPreset.speed),
          AwgGenerationRequest(version: AwgVersion.v2),
          AwgGenerationRequest(
            version: AwgVersion.v15,
            mimicry: AwgMimicry.dnsQuery,
          ),
        ]) {
          for (var seed = 0; seed < 50; seed++) {
            final settings = await generateAwgObfuscation(
              request,
              random: Random(seed),
            );
            final transport =
                int.tryParse(
                  '${settings[ConfigKeys.transportPacketJunkSize]}',
                ) ??
                0;

            for (final (key, packet) in const [
              (ConfigKeys.initPacketJunkSize, 148),
              (ConfigKeys.responsePacketJunkSize, 92),
              (ConfigKeys.cookieReplyPacketJunkSize, 64),
            ]) {
              final junk = settings[key];
              if (junk == null) continue;
              expect(
                (int.parse('$junk') + packet - transport - 32) % 16,
                isNot(0),
                reason: '${request.version.wireName}, $key, seed $seed',
              );
            }
          }
        }
      },
    );
  });

  group('the headers a preset randomizes', () {
    test(
      'four ranges that cannot overlap and are not the message types',
      () async {
        for (var seed = 0; seed < 50; seed++) {
          final settings = await generateAwgObfuscation(
            const AwgGenerationRequest(preset: AwgPreset.balanced),
            random: Random(seed),
          );

          final ranges = [
            for (final key in const [
              ConfigKeys.initPacketMagicHeader,
              ConfigKeys.responsePacketMagicHeader,
              ConfigKeys.underloadPacketMagicHeader,
              ConfigKeys.transportPacketMagicHeader,
            ])
              settings[key]! as String,
          ];

          var previousHigh = 4;
          for (final range in ranges) {
            expect(
              _low(range),
              greaterThan(previousHigh),
              reason: 'seed $seed',
            );
            expect(_high(range), greaterThanOrEqualTo(_low(range)));
            previousHigh = _high(range);
          }
          expect(previousHigh, lessThan(0x100000000), reason: 'a uint32');
        }
      },
    );

    test('below 2.0 a header is a single number', () async {
      final settings = await generateAwgObfuscation(
        const AwgGenerationRequest(
          preset: AwgPreset.balanced,
          version: AwgVersion.v15,
          mimicry: AwgMimicry.dnsQuery,
        ),
        random: Random(4),
      );

      expect(settings[ConfigKeys.initPacketMagicHeader], isNot(contains('-')));
      expect(awgVersionOf(settings), AwgVersion.v15);
    });
  });

  group('what a version defines', () {
    test('an older one is generated with fewer keys, not empty ones', () async {
      final settings = await generateAwgObfuscation(
        const AwgGenerationRequest(
          version: AwgVersion.v1,
          mimicry: AwgMimicry.dnsQuery,
        ),
        random: Random(4),
      );

      expect(settings.keys, contains(ConfigKeys.junkPacketCount));
      expect(
        settings.containsKey(ConfigKeys.cookieReplyPacketJunkSize),
        isFalse,
      );
      expect(settings.containsKey(ConfigKeys.headerProtectionKey), isFalse);
      expect(settings.containsKey(ConfigKeys.specialJunk1), isFalse);
      expect(awgVersionOf(settings), AwgVersion.v1);
    });

    test('a set reads back as the version it was asked for', () async {
      for (final version in AwgVersion.values) {
        final settings = await generateAwgObfuscation(
          AwgGenerationRequest(
            version: version,
            mimicry: AwgMimicry.stunBinding,
          ),
          random: Random(9),
        );

        expect(awgVersionOf(settings), version, reason: version.wireName);
      }
    });

    test('nothing at all is no version', () {
      expect(awgVersionOf(const <String, Object?>{}), isNull);
      expect(awgVersionOf(const <String, Object?>{'port': '55424'}), isNull);
    });

    test('a container is read by its parameters, the client half first', () {
      const config = AwgProtocolConfig(
        server: {
          ConfigKeys.protocolVersion: '3.1',
          ConfigKeys.specialJunk1: '<r 16>',
        },
        client: {ConfigKeys.transportPacketJunkSize: '32'},
      );

      expect(awgVersionOfConfig(config), AwgVersion.v2);
      expect(
        awgVersionOfConfig(
          const AwgProtocolConfig(
            server: {ConfigKeys.specialJunk1: '<r 16>'},
            client: {},
          ),
        ),
        AwgVersion.v15,
      );
    });

    test('a stored protocol_version alone is no version', () {
      expect(
        awgVersionOfConfig(
          const AwgProtocolConfig(
            server: {ConfigKeys.protocolVersion: '2'},
            client: {},
          ),
        ),
        isNull,
      );
    });
  });

  group('what a container can be told', () {
    test('the older container stops at the signature packets', () {
      final keys = containerObfuscationKeys(DockerContainer.awg);

      expect(keys, contains(ConfigKeys.specialJunk5));
      expect(keys, isNot(contains(ConfigKeys.cookieReplyPacketJunkSize)));
      expect(keys, isNot(contains(ConfigKeys.headerProtectionKey)));
    });

    test('the current one carries everything', () {
      expect(
        containerObfuscationKeys(DockerContainer.awg2),
        containsAll(ConfigKeys.awgProtocolKeys),
      );
    });

    test('a config for another protocol keeps its own keys', () {
      final trimmed = obfuscationFor(DockerContainer.awg, <String, Object?>{
        ConfigKeys.port: '55424',
        ConfigKeys.junkPacketCount: '5',
        ConfigKeys.headerProtectionKey: 'k',
      });

      expect(trimmed[ConfigKeys.port], '55424');
      expect(trimmed[ConfigKeys.junkPacketCount], '5');
      expect(trimmed.containsKey(ConfigKeys.headerProtectionKey), isFalse);
    });
  });
}
