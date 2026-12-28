import 'ssh_session.dart';

/// How far the host's clock runs ahead of [now], measured against the middle
/// of the round trip, null when `date` gives no number. Whole seconds, so a
/// second either way is noise.
Future<Duration?> readServerClockSkew(
  SshSession session, {
  DateTime Function() now = DateTime.now,
}) async {
  final sent = now();
  final result = await session.run(serverClockCommand);
  final received = now();

  final seconds = int.tryParse(result.stdout.trim());
  if (seconds == null) return null;
  final middle = sent.add(received.difference(sent) ~/ 2);
  return DateTime.fromMillisecondsSinceEpoch(
    seconds * 1000,
    isUtc: true,
  ).difference(middle);
}

const String serverClockCommand = 'date -u +%s';
