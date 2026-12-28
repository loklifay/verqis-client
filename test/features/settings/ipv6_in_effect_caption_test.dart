import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/features/settings/ipv6_in_effect_caption.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  String? note(
    Ipv6Mode chosen, {
    required Ipv6Mode mode,
    bool onXray = false,
    bool ownRoutes = false,
    Ipv6Mode? next,
    bool unread = false,
  }) => ipv6InEffectNote(l10n, chosen, (
    mode: mode,
    onXray: onXray,
    ownRoutes: ownRoutes,
    next: next,
    unread: unread,
  ));

  group('the note on the mode in effect', () {
    test('the chosen mode in effect needs no note', () {
      expect(note(Ipv6Mode.block, mode: Ipv6Mode.block), isNull);
    });

    test('a session refusing the edit is told apart from the next one', () {
      expect(
        note(Ipv6Mode.block, mode: Ipv6Mode.bypass, next: Ipv6Mode.block),
        l10n.connectionIpv6InEffectPending(
          l10n.connectionIpv6Bypass,
          l10n.connectionIpv6Blocked,
        ),
      );
    });

    test('a missing address is not blamed for a waiting edit', () {
      final text = note(
        Ipv6Mode.tunnel,
        mode: Ipv6Mode.bypass,
        next: Ipv6Mode.block,
      );

      expect(
        text,
        isNot(l10n.connectionIpv6InEffectNoAddress(l10n.connectionIpv6Bypass)),
      );
    });

    test('a session nobody can read claims nothing of itself', () {
      expect(
        note(Ipv6Mode.tunnel, mode: Ipv6Mode.block, unread: true),
        l10n.connectionIpv6InEffectUnread(l10n.connectionIpv6Blocked),
      );
    });

    test('an access with only an IPv6 address is why it is not blocked', () {
      for (final chosen in [Ipv6Mode.block, Ipv6Mode.bypass]) {
        expect(
          note(chosen, mode: Ipv6Mode.tunnel),
          l10n.connectionIpv6InEffectOnlyAddress(l10n.connectionIpv6Tunnel),
        );
      }
    });

    test('a config with its own routes says so', () {
      expect(
        note(Ipv6Mode.block, mode: Ipv6Mode.bypass, ownRoutes: true),
        l10n.connectionIpv6InEffectOwnRoutes(l10n.connectionIpv6Bypass),
      );
    });

    test('the reasons the setting cannot apply stay as they were', () {
      expect(
        note(Ipv6Mode.tunnel, mode: Ipv6Mode.block),
        l10n.connectionIpv6InEffectNoAddress(l10n.connectionIpv6Blocked),
      );
      expect(
        note(Ipv6Mode.tunnel, mode: Ipv6Mode.block, onXray: true),
        l10n.connectionIpv6InEffectXray(l10n.connectionIpv6Blocked),
      );
    });
  });
}
