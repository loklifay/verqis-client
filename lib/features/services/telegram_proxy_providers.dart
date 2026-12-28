import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../data/config/service_settings.dart';
import '../../data/install/telegram_proxy_check.dart';
import '../../data/ssh/server_session.dart';
import '../../domain/server/server.dart';
import '../../domain/service/service_container.dart';
import '../servers/servers_providers.dart';

part 'telegram_proxy_providers.g.dart';

/// Watched only once asked: every check costs an SSH session.
@riverpod
Future<TelegramProxyCheck> telegramProxyCheck(
  Ref ref,
  String serverId,
  ServiceContainer service,
) async {
  final server = ref
      .read(serversControllerProvider)
      .value
      ?.servers
      .withId(serverId);
  if (server?.credentials == null) {
    throw const ConfigFailure(ConfigFailureReason.missing);
  }
  final settings = telegramProxySettingsOf(server!, service);
  return withServerSession(
    ref,
    server,
    (session) => checkTelegramProxy(
      session,
      service,
      port: telegramProxyPortOf(settings),
      middleProxy: serviceFlag(
        settings,
        ServiceSettingKeys.telemtUseMiddleProxy,
      ),
    ),
  );
}

Map<String, Object?> telegramProxySettingsOf(
  Server server,
  ServiceContainer service,
) {
  for (final container in server.serviceContainers) {
    if (container.containerName == service.wireName) {
      return container.serviceSettings;
    }
  }
  return const <String, Object?>{};
}

int telegramProxyPortOf(Map<String, Object?> settings) =>
    int.tryParse(servicePort(settings, ServiceDefaults.telegramPort)) ??
    int.parse(ServiceDefaults.telegramPort);
