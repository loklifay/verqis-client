import 'package:verqis_client/data/config/awg_settings.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:flutter_test/flutter_test.dart';

/// A key as `awg genkey` prints one: 32 bytes in base64.
const String _key = 'MPp5aDTY9YkMw3qsx/V7pgV034uLTiFEMDZcuVoTeUM=';

Map<String, AwgSettingProblem> check(Map<String, Object?> settings) =>
    validateAwgSettings(settings);

void main() {
  test('an empty parameter is never a problem', () {
    expect(check(const {}), isEmpty);
    expect(
      check(const {'Jc': '', 'H1': '', 'I1': '', 'HeaderProtectionKey': ''}),
      isEmpty,
    );
  });

  test('the counts and sizes are whole numbers', () {
    expect(check(const {'Jc': '5', 'S1': '77'}), isEmpty);
    expect(check(const {'Jc': 'five'}), {
      ConfigKeys.junkPacketCount: AwgSettingProblem.notANumber,
    });
    expect(check(const {'S2': '-1'}), {
      ConfigKeys.responsePacketJunkSize: AwgSettingProblem.notANumber,
    });
  });

  test('a header is a number or a range that runs forwards', () {
    expect(check(const {'H1': '1', 'H2': '123-456'}), isEmpty);
    expect(check(const {'H3': '456-123'}), {
      ConfigKeys.underloadPacketMagicHeader: AwgSettingProblem.rangeReversed,
    });
    expect(check(const {'H4': '1-2-3'}), {
      ConfigKeys.transportPacketMagicHeader: AwgSettingProblem.notARange,
    });
  });

  test('no two headers share a value, an unset one being its type', () {
    expect(
      check(const {'H1': '100-200', 'H2': '201-300', 'H3': '7', 'H4': '8'}),
      isEmpty,
    );
    expect(check(const {'H1': '100-200', 'H2': '150-250'}), {
      ConfigKeys.initPacketMagicHeader: AwgSettingProblem.headersOverlap,
      ConfigKeys.responsePacketMagicHeader: AwgSettingProblem.headersOverlap,
    });
    expect(check(const {'H3': '100-200', 'H4': '200'}), {
      ConfigKeys.underloadPacketMagicHeader: AwgSettingProblem.headersOverlap,
      ConfigKeys.transportPacketMagicHeader: AwgSettingProblem.headersOverlap,
    });
    // The engine keeps 2 for an unset H2.
    expect(check(const {'H1': '1-5'}), {
      ConfigKeys.initPacketMagicHeader: AwgSettingProblem.headersOverlap,
    });
  });

  test('a range is spelled the way the client engine parses it', () {
    // The engine splits on the dash and parses each side as written.
    expect(check(const {'H1': '100 - 200'}), {
      ConfigKeys.initPacketMagicHeader: AwgSettingProblem.notARange,
    });
    expect(check(const {'H2': '100-4294967296'}), {
      ConfigKeys.responsePacketMagicHeader: AwgSettingProblem.notARange,
    });
    expect(check(const {'H3': '100-4294967295'}), isEmpty);
  });

  test('the timings are ranges too', () {
    expect(
      check(const {'RekeyTimeout': '3-7', 'MaxHandshakeAttempts': '20'}),
      isEmpty,
    );
    expect(check(const {'KeepaliveTimeout': 'soon'}), {
      ConfigKeys.keepaliveTimeout: AwgSettingProblem.notARange,
    });
  });

  test('the junk range cannot run backwards', () {
    expect(check(const {'Jmin': '10', 'Jmax': '50'}), isEmpty);
    expect(check(const {'Jmin': '50', 'Jmax': '10'}), {
      ConfigKeys.junkPacketMaxSize: AwgSettingProblem.rangeReversed,
    });
  });

  test('a junk packet that would be fragmented is refused', () {
    expect(check(const {'Jmax': '1499'}), isEmpty);
    expect(check(const {'Jmax': '1500'}), {
      ConfigKeys.junkPacketMaxSize: AwgSettingProblem.junkPacketTooLarge,
    });
  });

  test('FreeBSD takes no transport junk above what its module fits', () {
    Map<String, AwgSettingProblem> onFreeBsd(Map<String, Object?> settings) =>
        validateAwgSettings(settings, forFreeBsd: true);

    expect(onFreeBsd(const {'S4': '160'}), isEmpty);
    expect(onFreeBsd(const {'S4': '161'}), {
      ConfigKeys.transportPacketJunkSize:
          AwgSettingProblem.transportJunkTooLargeForFreeBsd,
    });
    expect(check(const {'S4': '161'}), isEmpty);
  });

  test('a signature packet is a sequence of tags and nothing else', () {
    expect(check(const {'I1': '<b 0xf1a2><r 12><rd 4><rc 8><t>'}), isEmpty);
    expect(check(const {'I2': 'hello'}), {
      ConfigKeys.specialJunk2: AwgSettingProblem.notTagged,
    });
    expect(check(const {'I3': '<b 0xf>'}), {
      ConfigKeys.specialJunk3: AwgSettingProblem.notTagged,
    });
  });

  test('the header protection key is a key', () {
    const paddings = {'S1': '12', 'S2': '12', 'S3': '12', 'S4': '12'};
    expect(check(const {...paddings, 'HeaderProtectionKey': _key}), isEmpty);
    expect(check(const {...paddings, 'HeaderProtectionKey': 'not a key'}), {
      ConfigKeys.headerProtectionKey: AwgSettingProblem.notAKey,
    });
  });

  test('header protection needs twelve bytes of every padding', () {
    // amneziawg-go fails the whole set below it, and an unset padding is 0.
    expect(
      check(const {
        'HeaderProtectionKey': _key,
        'S1': '12',
        'S2': '20',
        'S3': '12',
        'S4': '16',
      }),
      isEmpty,
    );
    expect(
      check(const {
        'HeaderProtectionKey': _key,
        'S1': '11',
        'S2': '20',
        'S4': '16',
      }),
      {
        ConfigKeys.initPacketJunkSize:
            AwgSettingProblem.paddingTooSmallForProtection,
        ConfigKeys.cookieReplyPacketJunkSize:
            AwgSettingProblem.paddingTooSmallForProtection,
      },
    );
    expect(check(const {'S1': '11'}), isEmpty);
  });

  group('what a timing will regret', () {
    // Every warning is read off `amneziawg-go`, not guessed.
    Map<String, AwgSettingWarning> warn(Map<String, Object?> settings) =>
        warnAboutAwgSettings(settings);

    test('the set the original generates is warned about for nothing', () {
      expect(
        warn(const {
          'RekeyAfterTime': '100-120',
          'RekeyTimeout': '3-7',
          'RejectAfterTime': '150-180',
          'KeepaliveTimeout': '5-15',
          'MaxHandshakeAttempts': '15-20',
        }),
        isEmpty,
      );
    });

    test('a rekey that can land after the key is already dead', () {
      // Rekeying starts at RekeyAfterTime, sending stops at RejectAfterTime.
      expect(
        warn(const {'RekeyAfterTime': '3600', 'RejectAfterTime': '1800'}),
        {'RekeyAfterTime': AwgSettingWarning.rekeyAfterExpiry},
      );
      expect(
        warn(const {
          'RekeyAfterTime': '1800-3400',
          'RejectAfterTime': '3600-7200',
        }),
        isEmpty,
      );
    });

    test('a refresh window that collapses to nothing', () {
      // RejectAfterTime minus keepalive minus rekey, clamped at zero.
      expect(
        warn(const {
          'RejectAfterTime': '20',
          'KeepaliveTimeout': '15',
          'RekeyTimeout': '10',
        })[ConfigKeys.rejectAfterTime],
        AwgSettingWarning.refreshWindowCollapsed,
      );
    });

    test('silence noticed only once the key is gone', () {
      expect(
        warn(const {
          'RejectAfterTime': '40-60',
          'KeepaliveTimeout': '30',
          'RekeyTimeout': '15',
        })[ConfigKeys.keepaliveTimeout],
        AwgSettingWarning.silenceNoticedTooLate,
      );
    });

    test('a handshake given up on sooner than upstream would', () {
      // Upstream retries for 90 s, three tries 5 s apart give up after 15.
      expect(warn(const {'MaxHandshakeAttempts': '3', 'RekeyTimeout': '5'}), {
        'MaxHandshakeAttempts': AwgSettingWarning.handshakeGivesUpEarly,
      });
      expect(
        warn(const {'MaxHandshakeAttempts': '10-15', 'RekeyTimeout': '15-30'}),
        isEmpty,
      );
    });

    test('trailers beside headers wide enough to pass for a handshake', () {
      // amneziawg-go #186: a transport fits H1–H3 width/2³² of the time.
      const wide = {
        'H1': '100-2000000',
        'H2': '3000000-7000000',
        'H3': '8000000-8000048',
        'S1': '40',
        'S2': '48',
        'S3': '56',
        'S4': '24',
        'RandomTrailers': 'on',
      };
      expect(warn(wide), {'H2': AwgSettingWarning.trailersTakenForHandshake});
      expect(warn({...wide, 'RandomTrailers': 'off'}), isEmpty);
      expect(
        warn(const {
          'H1': '100-2000',
          'H2': '3000-7000',
          'H3': '8000-8048',
          'RandomTrailers': 'on',
        }),
        isEmpty,
      );
      // Read at S4, a transport shows its own H4, which no H1–H3 contains.
      expect(warn({...wide, 'S1': '24', 'S2': '24', 'S3': '24'}), isEmpty);
      expect(warn({...wide, 'S3': '24'}), {
        'H2': AwgSettingWarning.trailersTakenForHandshake,
      });
    });

    test('a parameter nobody set is nobody else’s business', () {
      expect(warn(const {}), isEmpty);
      expect(warn(const {'RekeyAfterTime': '3600'}), isEmpty);
    });
  });
}
