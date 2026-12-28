import 'package:meta/meta.dart';

/// What the tunnel's notification on Android carries, each with the default a
/// new installation has.
@immutable
final class NotificationParts {
  const NotificationParts({
    this.speed = true,
    this.ping = true,
    this.pingSeconds = leastPingSeconds,
    this.sessionTime = false,
    this.serverName = true,
    this.protocol = true,
    this.reconnect = true,
    this.nextServer = false,
    this.liveUpdate = false,
  });

  static const int leastPingSeconds = 5;
  static const int mostPingSeconds = 60;
  static const int pingSecondsStep = 5;

  final bool speed;

  /// Measured through the tunnel, and only while the screen is on.
  final bool ping;
  final int pingSeconds;
  final bool sessionTime;

  /// The streamer mode removes it whatever this says.
  final bool serverName;
  final bool protocol;
  final bool reconnect;

  /// The next server of the session's group, shown where it has one.
  final bool nextServer;

  /// A Live Update of Android 16, which a quiet notification never becomes.
  final bool liveUpdate;

  static int boundedPingSeconds(int seconds) =>
      seconds.clamp(leastPingSeconds, mostPingSeconds);

  NotificationParts copyWith({
    bool? speed,
    bool? ping,
    int? pingSeconds,
    bool? sessionTime,
    bool? serverName,
    bool? protocol,
    bool? reconnect,
    bool? nextServer,
    bool? liveUpdate,
  }) => NotificationParts(
    speed: speed ?? this.speed,
    ping: ping ?? this.ping,
    pingSeconds: boundedPingSeconds(pingSeconds ?? this.pingSeconds),
    sessionTime: sessionTime ?? this.sessionTime,
    serverName: serverName ?? this.serverName,
    protocol: protocol ?? this.protocol,
    reconnect: reconnect ?? this.reconnect,
    nextServer: nextServer ?? this.nextServer,
    liveUpdate: liveUpdate ?? this.liveUpdate,
  );

  @override
  bool operator ==(Object other) =>
      other is NotificationParts &&
      other.speed == speed &&
      other.ping == ping &&
      other.pingSeconds == pingSeconds &&
      other.sessionTime == sessionTime &&
      other.serverName == serverName &&
      other.protocol == protocol &&
      other.reconnect == reconnect &&
      other.nextServer == nextServer &&
      other.liveUpdate == liveUpdate;

  @override
  int get hashCode => Object.hash(
    speed,
    ping,
    pingSeconds,
    sessionTime,
    serverName,
    protocol,
    reconnect,
    nextServer,
    liveUpdate,
  );
}
