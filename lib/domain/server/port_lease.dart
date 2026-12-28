import 'package:meta/meta.dart';

import 'port_forwarding.dart';

enum PortLeaseOrigin { app, natPmp }

/// A port of the pool a device holds for itself, as the server's port mapper
/// reports it. [expires] null holds until taken away.
@immutable
final class PortLease {
  const PortLease({
    required this.protocol,
    required this.external,
    required this.internal,
    required this.origin,
    this.address = '',
    this.name = '',
    this.created,
    this.expires,
  });

  /// [ForwardedProtocol.both] is never stored: the server keeps one per
  /// transport.
  final ForwardedProtocol protocol;
  final int external;
  final int internal;
  final PortLeaseOrigin origin;

  /// Empty where the mapper answered the device itself.
  final String address;
  final String name;
  final DateTime? created;
  final DateTime? expires;

  bool get forSession => expires != null;
}

/// What the mapper on the server says to the device asking it.
@immutable
final class PortMapperStatus {
  const PortMapperStatus({
    required this.allowed,
    required this.limit,
    required this.pool,
    required this.leases,
    this.publicAddress = '',
  });

  final bool allowed;

  /// [unlimitedPorts] or the most distinct numbers the device may hold.
  final int limit;
  final List<PortRange> pool;
  final List<PortLease> leases;
  final String publicAddress;

  /// tcp and udp on one number are one port, as the server counts.
  int get used => {for (final lease in leases) lease.external}.length;

  bool get full => limit != unlimitedPorts && used >= limit;
}

/// Why the mapper turned a request down, [silent] is no answer at all.
enum PortMapperRefusal {
  forbidden,
  limit,
  outsidePool,
  taken,
  exhausted,
  notFound,
  badRequest,
  silent,
}

sealed class PortMapperAnswer<T> {
  const PortMapperAnswer();
}

final class PortMapperGranted<T> extends PortMapperAnswer<T> {
  const PortMapperGranted(this.value);

  final T value;
}

final class PortMapperRefused<T> extends PortMapperAnswer<T> {
  const PortMapperRefused(this.refusal);

  final PortMapperRefusal refusal;
}
