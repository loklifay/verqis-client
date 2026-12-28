import 'package:meta/meta.dart';

import 'dns_transport.dart';

/// What a question passes on its way to a resolver, in this order. Plain DNS
/// has only the last. QUIC opens no connection apart from its handshake: there
/// [connection] is a datagram back, and [tls] the whole handshake.
enum ResolverStage {
  connection,
  tls,
  certificate,
  answer;

  static List<ResolverStage> of(DnsTransport transport) =>
      transport.isEncrypted ? values : const [answer];
}

/// Why a [ResolverStage] failed. The certificate alone fails for the first
/// three.
enum ResolverStageFailure {
  /// The certificate is somebody else's.
  name,
  untrusted,
  expired,

  /// Nothing came back in time.
  silent,

  /// SERVFAIL or REFUSED, after which a session asks the other resolver.
  declined,

  /// Something answered, and it was not DNS.
  foreign,
  failed,
}

/// How far a resolver got with two questions over one transport. Only the first
/// decides, the second shows what a warm connection costs.
@immutable
final class ResolverCheck {
  const ResolverCheck({
    this.failedAt,
    this.failure = ResolverStageFailure.failed,
    this.issuedTo,
    this.first,
    this.repeat,
  });

  /// Null for a resolver that answered.
  final ResolverStage? failedAt;

  /// Says something only with [failedAt].
  final ResolverStageFailure failure;

  /// A name the certificate does carry, with [ResolverStageFailure.name].
  final String? issuedTo;

  /// From the dial to the answer.
  final Duration? first;

  /// Null where the second question got no answer.
  final Duration? repeat;

  bool get answers => failedAt == null;

  @override
  bool operator ==(Object other) =>
      other is ResolverCheck &&
      other.failedAt == failedAt &&
      other.failure == failure &&
      other.issuedTo == issuedTo &&
      other.first == first &&
      other.repeat == repeat;

  @override
  int get hashCode => Object.hash(failedAt, failure, issuedTo, first, repeat);
}
