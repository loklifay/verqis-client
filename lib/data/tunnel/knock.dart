import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../core/logging/app_logger.dart';
import '../../domain/server/knock.dart';
import '../config/awg_tags.dart';

enum KnockOutcome {
  sent,

  matched,

  /// Reported, not acted on: this side does not judge the knock.
  mismatch,

  timeout,

  failed,
}

const AppLogger _logger = AppLogger('knock');

/// Entries run in order, one at a time. A failure does not stop the rest,
/// since the tunnel is tried either way.
Future<List<KnockOutcome>> performKnock(
  ServerKnock knock, {
  Random? random,
}) async {
  if (!knock.acts) return const <KnockOutcome>[];
  final entropy = random ?? Random.secure();
  final outcomes = <KnockOutcome>[];
  for (final entry in knock.entries) {
    final outcome = await _send(entry, entropy);
    _logger.debug(
      '${entry.transport.wireName} ${entry.endpoint}: '
      '${outcome.name}',
    );
    outcomes.add(outcome);
  }
  return outcomes;
}

Future<KnockOutcome> _send(KnockEntry entry, Random random) async {
  final payload = _bytesOf(entry.payload, random);
  final expected = entry.expectedResponse == null
      ? null
      : _bytesOf(entry.expectedResponse!, random);
  if (payload == null || (entry.expectedResponse != null && expected == null)) {
    return KnockOutcome.failed;
  }

  try {
    return switch (entry.transport) {
      KnockTransport.udp => await _overUdp(entry, payload, expected),
      KnockTransport.tcp => await _overTcp(entry, payload, expected),
    };
  } on SocketException catch (error) {
    _logger.debug('${entry.endpoint} refused the knock: $error');
    return KnockOutcome.failed;
  } on TimeoutException {
    return KnockOutcome.timeout;
  }
}

Future<KnockOutcome> _overUdp(
  KnockEntry entry,
  Uint8List payload,
  Uint8List? expected,
) async {
  final addresses = await InternetAddress.lookup(entry.host);
  if (addresses.isEmpty) return KnockOutcome.failed;
  final address = addresses.first;
  final socket = await RawDatagramSocket.bind(
    address.type == InternetAddressType.IPv6
        ? InternetAddress.anyIPv6
        : InternetAddress.anyIPv4,
    0,
  );
  final answer = Completer<KnockOutcome>();
  StreamSubscription<RawSocketEvent>? events;
  Timer? deadline;

  try {
    events = socket.listen((event) {
      if (event != RawSocketEvent.read || expected == null) return;
      final datagram = socket.receive();
      if (datagram == null || answer.isCompleted) return;
      answer.complete(
        _sameBytes(datagram.data, expected)
            ? KnockOutcome.matched
            : KnockOutcome.mismatch,
      );
    });
    if (socket.send(payload, address, entry.port) == 0) {
      return KnockOutcome.failed;
    }
    if (expected == null) return KnockOutcome.sent;
    deadline = Timer(entry.timeout, () {
      if (!answer.isCompleted) answer.complete(KnockOutcome.timeout);
    });
    return await answer.future;
  } finally {
    deadline?.cancel();
    await events?.cancel();
    socket.close();
  }
}

Future<KnockOutcome> _overTcp(
  KnockEntry entry,
  Uint8List payload,
  Uint8List? expected,
) async {
  final socket = await Socket.connect(
    entry.host,
    entry.port,
    timeout: entry.timeout,
  );
  try {
    socket.add(payload);
    await socket.flush();
    if (expected == null) return KnockOutcome.sent;

    final answer = <int>[];
    try {
      await for (final chunk in socket.timeout(entry.timeout)) {
        answer.addAll(chunk);
        if (answer.length >= expected.length) break;
      }
    } on TimeoutException {
      return answer.isEmpty ? KnockOutcome.timeout : KnockOutcome.mismatch;
    }
    return _sameBytes(answer, expected)
        ? KnockOutcome.matched
        : KnockOutcome.mismatch;
  } finally {
    socket.destroy();
  }
}

/// Null when it is not a tag chain. A chain with random tags can never match
/// an answer.
Uint8List? _bytesOf(String chain, Random random) {
  final tags = parseAwgTags(chain);
  if (tags == null || tags.isEmpty) return null;
  return renderAwgTags(tags, random: random);
}

bool _sameBytes(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}
