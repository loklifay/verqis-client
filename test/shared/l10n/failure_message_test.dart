import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/l10n/failure_message.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every failure by kind: the compiler cannot see a reason given another's
/// sentence.
final Map<String, List<AppFailure>> _byKind = <String, List<AppFailure>>{
  'ssh': SshFailureReason.values.map(SshFailure.new).toList(),
  'server': ServerFailureReason.values.map(ServerFailure.new).toList(),
  'patch': PatchFailureReason.values.map(PatchFailure.new).toList(),
  'config': ConfigFailureReason.values.map(ConfigFailure.new).toList(),
  'tunnel': TunnelFailureReason.values.map(TunnelFailure.new).toList(),
  'platform': PlatformFailureReason.values.map(PlatformFailure.new).toList(),
  'storage': StorageFailureReason.values.map(StorageFailure.new).toList(),
  'webdav': WebDavFailureReason.values.map(WebDavFailure.new).toList(),
};

void main() {
  for (final locale in AppLocalizations.supportedLocales) {
    group(locale.languageCode, () {
      late AppLocalizations l10n;

      setUp(() async {
        l10n = await AppLocalizations.delegate.load(locale);
      });

      test('every failure says something', () {
        for (final failures in _byKind.values) {
          for (final failure in failures) {
            expect(
              failure.localized(l10n).trim(),
              isNotEmpty,
              reason: '$failure has no message',
            );
          }
        }
      });

      test('no two failures of a kind say the same thing', () {
        for (final MapEntry(key: kind, value: failures) in _byKind.entries) {
          final seen = <String, AppFailure>{};
          for (final failure in failures) {
            final message = failure.localized(l10n);
            expect(
              seen,
              isNot(contains(message)),
              reason: '$kind: $failure and ${seen[message]} share a message',
            );
            seen[message] = failure;
          }
        }
      });
    });
  }

  test('a provider\'s refusal says its own words, else a refusal', () async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));

    expect(
      const SubscriptionFailure(
        SubscriptionFailureReason.provider,
        said: 'Quota exceeded',
      ).localized(l10n),
      'Quota exceeded',
    );
    expect(
      const SubscriptionFailure(SubscriptionFailureReason.provider)
          .localized(l10n),
      l10n.failureSubscriptionRefused,
    );
  });

  test('an unsupported protocol is named when the import knows it', () async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));

    expect(
      const ConfigFailure(
        ConfigFailureReason.unsupportedProtocol,
        detail: 'tuic',
      ).localized(l10n),
      l10n.failureConfigUnsupportedProtocolNamed('tuic'),
    );
    expect(
      const ConfigFailure(ConfigFailureReason.unsupportedProtocol)
          .localized(l10n),
      l10n.failureConfigUnsupportedProtocol,
    );
  });

  test('a dropped connection is not an unreachable server', () async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));

    expect(
      const SshFailure(SshFailureReason.connectionLost).localized(l10n),
      isNot(const SshFailure(SshFailureReason.unreachable).localized(l10n)),
    );
    expect(
      const SshFailure(SshFailureReason.connectionLost).localized(l10n),
      isNot(contains('port')),
    );
  });
}
