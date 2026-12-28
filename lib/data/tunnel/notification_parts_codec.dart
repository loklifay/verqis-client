import '../../domain/settings/notification_parts.dart';

/// The block `NotificationParts.of` reads on Android, keys added there and
/// here in the same change.
Map<String, Object?> encodeNotificationParts(NotificationParts parts) =>
    <String, Object?>{
      'speed': parts.speed,
      'ping': parts.ping,
      'pingSeconds': parts.pingSeconds,
      'sessionTime': parts.sessionTime,
      'serverName': parts.serverName,
      'protocol': parts.protocol,
      'reconnect': parts.reconnect,
      'nextServer': parts.nextServer,
      'liveUpdate': parts.liveUpdate,
    };
