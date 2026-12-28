import 'package:meta/meta.dart';

/// Telegram's own SOCKS5 link (core.telegram.org/api/links): `t.me` for the
/// camera of another device, `tg:` for Telegram on this one.
Uri telegramSocksLink({
  required String host,
  required String port,
  required String user,
  required String password,
  bool web = false,
}) => Uri(
  scheme: web ? 'https' : 'tg',
  host: web ? 't.me' : 'socks',
  path: web ? '/socks' : null,
  queryParameters: {
    'server': host,
    'port': port,
    'user': user,
    'pass': password,
  },
);

/// Which of the relay's endpoints carried a datacenter's answer.
enum TelegramEndpointKind { fronting, worker, community, direct }

/// Why no endpoint carried one.
enum TelegramReachFailure {
  /// None connected.
  unreached,

  /// Some connected and none relayed an answer: a front for something other
  /// than Telegram.
  silent,

  /// The check ran out of time before every endpoint was asked.
  unfinished,
}

/// One datacenter as the check found it: reached through [endpoint], or not
/// for [failure].
@immutable
final class TelegramReach {
  const TelegramReach.reached({
    required this.datacenter,
    required String this.endpoint,
    required TelegramEndpointKind this.kind,
    required this.elapsed,
  }) : failure = null;

  const TelegramReach.failed({
    required this.datacenter,
    required TelegramReachFailure this.failure,
  }) : endpoint = null,
       kind = null,
       elapsed = Duration.zero;

  final int datacenter;
  final String? endpoint;
  final TelegramEndpointKind? kind;
  final Duration elapsed;
  final TelegramReachFailure? failure;
}

@immutable
final class TelegramCheckOutcome {
  const TelegramCheckOutcome(this.datacenters, {this.held = false});

  final List<TelegramReach> datacenters;

  /// The desktop's kill switch blocks with no tunnel up, so nothing was asked.
  final bool held;
}

/// The desktop's loopback port Telegram is pointed at. The credentials are
/// made up the first time the relay is turned on, and empty until then.
@immutable
final class TelegramRelayPort {
  const TelegramRelayPort({
    required this.port,
    this.user = '',
    this.password = '',
  });

  /// Far from the ports other relays for Telegram take by default, such as
  /// 1443 and 1080, which may be running beside this one.
  static const int defaultPort = 11443;

  final int port;
  final String user;
  final String password;

  bool get hasCredentials => user.isNotEmpty && password.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is TelegramRelayPort &&
      other.port == port &&
      other.user == user &&
      other.password == password;

  @override
  int get hashCode => Object.hash(port, user, password);
}

enum TelegramRelayState {
  off,
  listening,

  /// The port would not open: taken by another program or reserved.
  failed,
}

/// The desktop port as the service holds it.
@immutable
final class TelegramRelayStatus {
  const TelegramRelayStatus(this.state, {this.port, this.held = false});

  static const TelegramRelayStatus off = TelegramRelayStatus(
    TelegramRelayState.off,
  );

  final TelegramRelayState state;
  final int? port;

  /// Refusing its flows while the kill switch blocks with no tunnel up.
  final bool held;
}
