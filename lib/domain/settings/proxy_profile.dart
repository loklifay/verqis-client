import 'dart:convert';

import 'package:meta/meta.dart';

import '../../core/collections.dart';
import '../network/trusted_network.dart';

/// A property of the session, not a second switch: one flow has one way out.
enum ProxyMode {
  /// The session takes the default route of the whole device.
  off,

  /// This machine only, and only what asked for it.
  loopback,

  /// The same port, reachable by the whole network.
  share;

  static ProxyMode parse(Object? value) => switch (value) {
    'loopback' => ProxyMode.loopback,
    'share' => ProxyMode.share,
    _ => ProxyMode.off,
  };

  String get wire => name;
}

const int defaultProxyPort = 1080;

/// SOCKS5 writes the length of a name and of a password in one byte.
bool fitsSocks5Credential(String value) => utf8.encode(value).length <= 255;

/// HTTP ends the name at the first colon. A password may carry one.
bool fitsHttpUser(String user) => !user.contains(':');

/// An application setting, not a server record: the same server is
/// reached either way, and the credentials outlive any one of them.
@immutable
final class ProxyProfile {
  const ProxyProfile({
    this.mode = ProxyMode.off,
    this.port = defaultProxyPort,
    this.user = '',
    this.password = '',
    this.rulesApply = true,
  });

  static const ProxyProfile disabled = ProxyProfile();

  final ProxyMode mode;
  final int port;
  final String user;

  /// Never absent while the mode is on, or every process on the machine gets an
  /// open proxy.
  final String password;

  /// On by default, so the port answers as the tunnel under the same policy would.
  final bool rulesApply;

  bool get enabled => mode != ProxyMode.off;

  bool get shared => mode == ProxyMode.share;

  /// A mode that is on with no credentials is refused by the engine.
  bool get complete =>
      !enabled ||
      (user.isNotEmpty && password.isNotEmpty && port >= 1 && port <= 65535);

  /// The sharing mode binds every interface, so there the session's report is
  /// shown instead.
  String get loopbackAddress => '127.0.0.1:$port';

  /// Whether a client set up for one reaches the other: the rules decide
  /// only where traffic goes.
  bool sameListener(ProxyProfile other) =>
      other.mode == mode &&
      other.port == port &&
      other.user == user &&
      other.password == password;

  ProxyProfile copyWith({
    ProxyMode? mode,
    int? port,
    String? user,
    String? password,
    bool? rulesApply,
  }) => ProxyProfile(
    mode: mode ?? this.mode,
    port: port ?? this.port,
    user: user ?? this.user,
    password: password ?? this.password,
    rulesApply: rulesApply ?? this.rulesApply,
  );

  @override
  bool operator ==(Object other) =>
      other is ProxyProfile &&
      other.mode == mode &&
      other.port == port &&
      other.user == user &&
      other.password == password &&
      other.rulesApply == rulesApply;

  @override
  int get hashCode => Object.hash(mode, port, user, password, rulesApply);
}

/// Not stored: a remembered address would point at a closed port.
@immutable
final class ProxySession {
  const ProxySession({
    required this.listening,
    this.shared = false,
    this.reachable = '',
    this.addresses = const [],
    this.clients,
    this.guests,
  });

  static const ProxySession none = ProxySession(listening: '');

  /// As bound, which may differ from what was asked for.
  final String listening;

  final bool shared;

  /// Empty where no neighbour could reach it.
  final String reachable;

  /// This machine's address on each of its networks, [reachable]'s first.
  /// Empty where the platform names one network only.
  final List<ProxyAddress> addresses;

  /// Addresses with a stream open on the port, null where the engine does not
  /// count them.
  final int? clients;

  /// The invitations in force, null where the port takes no guests.
  final List<ProxyGuest>? guests;

  bool get running => listening.isNotEmpty;

  ProxyMode get mode => switch (this) {
    _ when !running => ProxyMode.off,
    ProxySession(shared: true) => ProxyMode.share,
    _ => ProxyMode.loopback,
  };

  int? get port => running ? int.tryParse(listening.split(':').last) : null;

  /// Shared, yet on no network a neighbour could reach it through.
  bool get unreachable => running && shared && reachable.isEmpty;

  /// In the sharing mode this machine's network address, since `0.0.0.0` cannot
  /// be typed into a browser.
  String get address => addressVia(null);

  /// [chosen] while the machine still stands on its network, [reachable]
  /// otherwise.
  String shareHost(String? chosen) =>
      shareHostAmong(addresses, chosen) ?? reachable;

  /// [address] on the network of [chosen] while the machine still stands on
  /// it.
  String addressVia(String? chosen) {
    if (!running) return '';
    final reachable = shareHost(chosen);
    if (!shared || reachable.isEmpty) return listening;
    return hostAndPort(reachable, listening.split(':').last);
  }

  @override
  bool operator ==(Object other) =>
      other is ProxySession &&
      other.listening == listening &&
      other.shared == shared &&
      other.reachable == reachable &&
      listsEqual(other.addresses, addresses) &&
      other.clients == clients &&
      (guests == null) == (other.guests == null) &&
      listsEqual(other.guests ?? const [], guests ?? const []);

  @override
  int get hashCode => Object.hash(
    listening,
    shared,
    reachable,
    Object.hashAll(addresses),
    clients,
    Object.hashAll(guests ?? const [null]),
  );
}

/// How long an invitation lasts. [untilDisconnected] ends with the session, as
/// the others do when it goes first.
enum ProxyGuestTerm {
  hour(Duration(hours: 1)),
  fourHours(Duration(hours: 4)),
  untilDisconnected(null);

  const ProxyGuestTerm(this.lifetime);

  final Duration? lifetime;
}

/// Somebody else let in at the shared port, as the session tells of them: the
/// credentials went with the [ProxyInvitation] and are kept nowhere.
@immutable
final class ProxyGuest {
  const ProxyGuest({required this.id, this.until, this.localNetwork = false});

  /// A number, counted up through one session.
  final String id;

  /// Null for as long as the session is up.
  final DateTime? until;

  final bool localNetwork;

  bool isOver(DateTime now) => !(until?.isAfter(now) ?? true);

  @override
  bool operator ==(Object other) =>
      other is ProxyGuest &&
      other.id == id &&
      other.until == until &&
      other.localNetwork == localNetwork;

  @override
  int get hashCode => Object.hash(id, until, localNetwork);
}

/// What a guest signs in with, held only by the window that shows it once.
@immutable
final class ProxyInvitation {
  const ProxyInvitation({
    required this.id,
    required this.user,
    required this.password,
    required this.term,
    required this.localNetwork,
  });

  final String id;
  final String user;
  final String password;
  final ProxyGuestTerm term;
  final bool localNetwork;
}

/// [chosen] while it is among [networks], the first of them otherwise, null
/// with none.
String? shareHostAmong(List<ProxyAddress> networks, String? chosen) {
  if (networks.isEmpty) return null;
  return networks.any((network) => network.address == chosen)
      ? chosen
      : networks.first.address;
}

/// An IPv6 [host] in brackets, as an address with a port writes it.
String hostAndPort(String host, Object port) =>
    host.contains(':') ? '[$host]:$port' : '$host:$port';

@immutable
final class ProxyAddress {
  const ProxyAddress({required this.address, required this.transport});

  final String address;
  final NetworkTransport transport;

  @override
  bool operator ==(Object other) =>
      other is ProxyAddress &&
      other.address == address &&
      other.transport == transport;

  @override
  int get hashCode => Object.hash(address, transport);
}
