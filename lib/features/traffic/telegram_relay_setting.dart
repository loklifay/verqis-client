import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop/service_setting_sync.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/desktop/service_protocol.dart';
import '../../data/traffic/telegram_check.dart';
import '../../domain/traffic/telegram_endpoints.dart';
import '../../domain/traffic/telegram_relay.dart';
import '../../l10n/app_localizations.dart';
import '../settings/settings_providers.dart';
import 'telegram_community_providers.dart';
import 'traffic_providers.dart';

/// The port as the service is to hold it.
@immutable
final class TelegramRelayRequest {
  const TelegramRelayRequest({
    required this.enabled,
    required this.port,
    required this.endpoints,
  });

  final bool enabled;
  final TelegramRelayPort port;
  final TelegramEndpoints endpoints;

  @override
  bool operator ==(Object other) =>
      other is TelegramRelayRequest &&
      other.enabled == enabled &&
      other.port == port &&
      other.endpoints == endpoints;

  @override
  int get hashCode => Object.hash(enabled, port, endpoints);
}

/// Acts with no session at all, so it does not ride along with the config. The
/// service keeps its copy for a Telegram that starts with the system.
final class TelegramRelaySetting extends ServiceSetting<TelegramRelayRequest> {
  const TelegramRelaySetting();

  @override
  AppLogger get logger => const AppLogger('telegram');

  @override
  bool enabled(WidgetRef ref) => ref.watch(onDesktopHostProvider);

  @override
  void watch(WidgetRef ref, void Function({required bool byHand}) changed) {
    void byHand(Object? previous, Object? next) => changed(byHand: true);
    ref.listen(dpiBypassEnabledControllerProvider, byHand);
    ref.listen(dpiTelegramRelayControllerProvider, byHand);
    ref.listen(dpiTelegramPortControllerProvider, byHand);
    ref.listen(telegramEndpointsProvider, byHand);
  }

  @override
  TelegramRelayRequest read(WidgetRef ref) {
    final port = ref.read(dpiTelegramPortControllerProvider);
    return TelegramRelayRequest(
      enabled:
          ref.read(dpiBypassEnabledControllerProvider) &&
          ref.read(dpiTelegramRelayControllerProvider) &&
          port.hasCredentials,
      port: port,
      endpoints: ref.read(telegramEndpointsProvider),
    );
  }

  @override
  bool same(TelegramRelayRequest left, TelegramRelayRequest right) =>
      left == right;

  /// Always: a reset of the settings closes the window without telling the
  /// service, which would otherwise keep the port open.
  @override
  bool worthSaying(WidgetRef ref, TelegramRelayRequest value) => true;

  @override
  (String, Map<String, Object?>) request(TelegramRelayRequest value) =>
      telegramRelayRequest(value);

  @override
  String failureMessage(AppLocalizations l10n, AppFailure failure) =>
      l10n.dpiTelegramPortNotDelivered;
}

(String, Map<String, Object?>) telegramRelayRequest(
  TelegramRelayRequest value,
) => (
  ServiceProtocol.methodTelegramRelay,
  <String, Object?>{
    'enabled': value.enabled,
    'port': value.port.port,
    'user': value.port.user,
    'password': value.port.password,
    ...encodeTelegramEndpoints(value.endpoints),
  },
);
