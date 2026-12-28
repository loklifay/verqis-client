import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop/service_setting_sync.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/desktop/service_protocol.dart';
import '../../domain/connection/connection_state.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/l10n/failure_message.dart';
import '../home/connection_providers.dart';
import '../traffic/traffic_providers.dart';
import 'settings_providers.dart';

/// Null for a log that is off or has no end. [connected] restates it with every
/// session: whoever raises one becomes the log's reader, and the deadline the
/// service holds may be another account's.
typedef LogDeadline = ({DateTime? until, bool connected});

/// The service wipes its log by this with no window open. The window wipes it
/// too, so a push that failed is not announced.
final class LogDeadlineSetting extends ServiceSetting<LogDeadline> {
  const LogDeadlineSetting();

  @override
  AppLogger get logger => const AppLogger('logs');

  @override
  bool enabled(WidgetRef ref) => ref.watch(onDesktopHostProvider);

  @override
  void watch(WidgetRef ref, void Function({required bool byHand}) changed) {
    ref
      ..listen(loggingUntilProvider, (_, _) => changed(byHand: false))
      ..listen(
        connectionStateControllerProvider,
        (_, _) => changed(byHand: false),
      );
  }

  @override
  LogDeadline read(WidgetRef ref) => (
    until: ref.read(loggingUntilProvider),
    connected:
        ref.read(connectionStateControllerProvider) ==
        ConnectionStatus.connected,
  );

  @override
  bool same(LogDeadline left, LogDeadline right) => left == right;

  /// None is said too: the service may hold one from before the log was
  /// switched off past it.
  @override
  bool worthSaying(WidgetRef ref, LogDeadline value) => true;

  @override
  (String, Map<String, Object?>) request(LogDeadline value) => (
    ServiceProtocol.methodLogUntil,
    <String, Object?>{'untilMillis': value.until?.millisecondsSinceEpoch ?? 0},
  );

  @override
  String failureMessage(AppLocalizations l10n, AppFailure failure) =>
      failure.localized(l10n);
}
