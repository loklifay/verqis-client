import 'package:meta/meta.dart';

/// Port knocking. The payload uses the AmneziaWG signature tag chain —
/// `<b 0x...>`, `<r N>`, `<rd N>`, `<rc N>`, `<t>`, not a second grammar.
@immutable
final class KnockEntry {
  const KnockEntry({
    required this.host,
    required this.port,
    required this.transport,
    required this.payload,
    this.expectedResponse,
    this.timeout = defaultTimeout,
  });

  static const Duration defaultTimeout = Duration(seconds: 2);

  final String host;
  final int port;
  final KnockTransport transport;

  final String payload;

  /// Null for a one-way knock. A mismatch is reported but does not stop the
  /// connection.
  final String? expectedResponse;

  final Duration timeout;

  String get endpoint => '$host:$port';

  @override
  bool operator ==(Object other) =>
      other is KnockEntry &&
      other.host == host &&
      other.port == port &&
      other.transport == transport &&
      other.payload == payload &&
      other.expectedResponse == expectedResponse &&
      other.timeout == timeout;

  @override
  int get hashCode =>
      Object.hash(host, port, transport, payload, expectedResponse, timeout);
}

enum KnockTransport {
  udp('udp'),
  tcp('tcp');

  const KnockTransport(this.wireName);

  final String wireName;

  static KnockTransport? fromWireName(String? name) {
    for (final transport in KnockTransport.values) {
      if (transport.wireName == name?.trim().toLowerCase()) return transport;
    }
    return null;
  }
}

/// What a server asks this device to send before connecting. [allowed] is local,
/// false by default and never exported: bytes sent to an imported file's
/// addresses before any tunnel expose the real address.
@immutable
final class ServerKnock {
  const ServerKnock({
    this.entries = const <KnockEntry>[],
    this.allowed = false,
  });

  static const ServerKnock none = ServerKnock();

  final List<KnockEntry> entries;
  final bool allowed;

  bool get isEmpty => entries.isEmpty;

  bool get acts => allowed && entries.isNotEmpty;

  /// In order and without repeats, for the permission prompt to name.
  List<String> get endpoints => <String>[
    for (final entry in entries)
      if (!entries
          .take(entries.indexOf(entry))
          .any((earlier) => earlier.endpoint == entry.endpoint))
        entry.endpoint,
  ];

  ServerKnock copyWith({List<KnockEntry>? entries, bool? allowed}) =>
      ServerKnock(
        entries: entries ?? this.entries,
        allowed: allowed ?? this.allowed,
      );
}
