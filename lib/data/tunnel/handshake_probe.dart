/// The obfuscation is rebuilt as `amneziawg-go` sends it: signature packets,
/// junk, then the initiation behind `S1` with an `H1` header, under header
/// protection. A server set up otherwise drops all of it silently.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../config/awg_tags.dart';
import '../config/config_keys.dart';
import 'noise_handshake.dart';
import 'probe_address.dart';
import 'probe_result.dart';

/// Plain WireGuard is this with nothing set.
final class AwgObfuscation {
  const AwgObfuscation({
    this.junkCount = 0,
    this.junkMinSize = 0,
    this.junkMaxSize = 0,
    this.initiationJunk = 0,
    this.responseJunk = 0,
    this.cookieJunk = 0,
    this.initiationHeader = const AwgHeaderRange(messageTypeInitiation),
    this.responseHeader = const AwgHeaderRange(messageTypeResponse),
    this.cookieHeader = const AwgHeaderRange(messageTypeCookieReply),
    this.signatures = const <List<AwgTag>>[],
    this.headerProtectionKey,
  });

  /// From the client half of a stored config, under the wg-quick names.
  factory AwgObfuscation.fromConfig(Map<String, Object?> client) {
    String? read(String key) {
      final value = client[key];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    int number(String key) => int.tryParse(read(key) ?? '') ?? 0;

    final signatures = <List<AwgTag>>[];
    for (final key in const <String>[
      ConfigKeys.specialJunk1,
      ConfigKeys.specialJunk2,
      ConfigKeys.specialJunk3,
      ConfigKeys.specialJunk4,
      ConfigKeys.specialJunk5,
    ]) {
      final tags = parseAwgTags(read(key) ?? '');
      if (tags != null && tags.isNotEmpty) signatures.add(tags);
    }

    final key = read(ConfigKeys.headerProtectionKey);
    Uint8List? protection;
    if (key != null) {
      try {
        final bytes = base64.decode(key);
        if (bytes.length == 32) protection = bytes;
      } on FormatException {
        protection = null;
      }
    }

    return AwgObfuscation(
      junkCount: number(ConfigKeys.junkPacketCount),
      junkMinSize: number(ConfigKeys.junkPacketMinSize),
      junkMaxSize: number(ConfigKeys.junkPacketMaxSize),
      initiationJunk: number(ConfigKeys.initPacketJunkSize),
      responseJunk: number(ConfigKeys.responsePacketJunkSize),
      cookieJunk: number(ConfigKeys.cookieReplyPacketJunkSize),
      initiationHeader: AwgHeaderRange.parse(
        read(ConfigKeys.initPacketMagicHeader),
        messageTypeInitiation,
      ),
      responseHeader: AwgHeaderRange.parse(
        read(ConfigKeys.responsePacketMagicHeader),
        messageTypeResponse,
      ),
      cookieHeader: AwgHeaderRange.parse(
        read(ConfigKeys.underloadPacketMagicHeader),
        messageTypeCookieReply,
      ),
      signatures: signatures,
      headerProtectionKey: protection,
    );
  }

  final int junkCount;
  final int junkMinSize;
  final int junkMaxSize;
  final int initiationJunk;
  final int responseJunk;
  final int cookieJunk;
  final AwgHeaderRange initiationHeader;
  final AwgHeaderRange responseHeader;
  final AwgHeaderRange cookieHeader;
  final List<List<AwgTag>> signatures;
  final Uint8List? headerProtectionKey;

  /// The nonce is the datagram's first twelve bytes, so a shorter prefix is
  /// never protected, as in `amneziawg-go`.
  bool get protectsHeaders =>
      headerProtectionKey != null && initiationJunk >= _nonceLength;
}

/// One number, or `lo-hi`.
final class AwgHeaderRange {
  const AwgHeaderRange(this.low, [int? high]) : high = high ?? low;

  factory AwgHeaderRange.parse(String? value, int fallback) {
    if (value == null) return AwgHeaderRange(fallback);
    final parts = value.split('-');
    if (parts.length > 2) return AwgHeaderRange(fallback);
    final low = int.tryParse(parts.first);
    final high = parts.length == 2 ? int.tryParse(parts[1]) : low;
    if (low == null || high == null || high < low) {
      return AwgHeaderRange(fallback);
    }
    return AwgHeaderRange(low, high);
  }

  final int low;
  final int high;

  bool contains(int value) => value >= low && value <= high;

  int pick(Random random) =>
      high == low ? low : low + random.nextInt(high - low + 1);

  String get wire => high == low ? '$low' : '$low-$high';
}

const int _nonceLength = 12;

/// Runs on its own isolate: three X25519 exchanges are more than a frame can
/// spare. [until] closes the socket there and answers `cancelled`.
Future<ProbeResult> probeHandshake({
  required String host,
  required int port,
  required String clientPrivateKey,
  required String serverPublicKey,
  String? presharedKey,
  Map<String, Object?> obfuscation = const <String, Object?>{},
  Duration timeout = const Duration(seconds: 4),
  Future<void>? until,
}) async {
  final stopPort = Completer<SendPort>();
  final stopPorts = RawReceivePort((Object? port) {
    if (port is SendPort && !stopPort.isCompleted) stopPort.complete(port);
  }, 'handshake-probe-stop');
  unawaited(until?.then((_) async => (await stopPort.future).send(null)));
  try {
    return await Isolate.run(
      _probeAside(
        stopPorts.sendPort,
        host: host,
        port: port,
        clientPrivateKey: clientPrivateKey,
        serverPublicKey: serverPublicKey,
        presharedKey: presharedKey,
        obfuscation: obfuscation,
        timeout: timeout,
      ),
    );
  } finally {
    stopPorts.close();
  }
}

/// Top level, so the closure sent to the isolate captures only these.
Future<ProbeResult> Function() _probeAside(
  SendPort stopPorts, {
  required String host,
  required int port,
  required String clientPrivateKey,
  required String serverPublicKey,
  required String? presharedKey,
  required Map<String, Object?> obfuscation,
  required Duration timeout,
}) => () async {
  final stopped = Completer<void>();
  final stop = RawReceivePort((Object? _) {
    if (!stopped.isCompleted) stopped.complete();
  }, 'handshake-probe-stopped');
  stopPorts.send(stop.sendPort);
  try {
    return await runHandshakeProbe(
      host: host,
      port: port,
      clientPrivateKey: clientPrivateKey,
      serverPublicKey: serverPublicKey,
      presharedKey: presharedKey,
      obfuscation: AwgObfuscation.fromConfig(obfuscation),
      timeout: timeout,
      until: stopped.future,
    );
  } finally {
    stop.close();
  }
};

/// On the calling isolate, for tests.
Future<ProbeResult> runHandshakeProbe({
  required String host,
  required int port,
  required String clientPrivateKey,
  required String serverPublicKey,
  String? presharedKey,
  AwgObfuscation obfuscation = const AwgObfuscation(),
  Duration timeout = const Duration(seconds: 4),
  Random? random,
  Future<void>? until,
  AddressLookup lookup = InternetAddress.lookup,
}) async {
  final answer = Completer<ProbeResult>();
  void finish(ProbeResult result) {
    if (!answer.isCompleted) answer.complete(result);
  }

  unawaited(until?.then((_) => finish(const ProbeUnaskable('cancelled'))));
  final entropy = random ?? Random.secure();
  final senderIndex = entropy.nextInt(0xffffffff) + 1;
  final initiation = await buildNoiseInitiation(
    clientPrivateKey: clientPrivateKey,
    serverPublicKey: serverPublicKey,
    presharedKey: presharedKey,
    senderIndex: senderIndex,
    messageType: obfuscation.initiationHeader.pick(entropy),
  );
  if (initiation == null) {
    return const ProbeUnaskable('keys');
  }

  final address = await probeAddress(host, lookup: lookup);
  if (address == null) return const ProbeUnaskable('name');
  if (answer.isCompleted) return answer.future;

  final RawDatagramSocket socket;
  try {
    socket = await RawDatagramSocket.bind(
      address.type == InternetAddressType.IPv6
          ? InternetAddress.anyIPv6
          : InternetAddress.anyIPv4,
      0,
    );
  } on SocketException {
    return const ProbeUnaskable('socket');
  }

  final datagrams = await _datagramsFor(initiation, obfuscation, entropy);
  if (answer.isCompleted) {
    socket.close();
    return answer.future;
  }
  final started = Stopwatch()..start();

  // A datagram the send buffer cannot take is lost, so queue and wait.
  final queue = <Uint8List>[];
  void pump() {
    while (queue.isNotEmpty) {
      if (socket.send(queue.first, address, port) == 0) {
        socket.writeEventsEnabled = true;
        return;
      }
      queue.removeAt(0);
    }
  }

  void send() {
    queue.addAll(datagrams);
    pump();
  }

  final events = socket.listen((event) async {
    if (event == RawSocketEvent.write) {
      pump();
      return;
    }
    if (event != RawSocketEvent.read) return;
    final elapsed = started.elapsed;
    final datagram = socket.receive();
    if (datagram == null) return;
    if (await _isAnswer(datagram.data, initiation, obfuscation)) {
      finish(ProbeAnswered(elapsed));
    }
  }, onError: (Object _) => finish(const ProbeSilence()));

  send();
  // One repeat halfway, so a single lost datagram is not a dead server.
  final retry = Timer(timeout ~/ 2, send);
  final deadline = Timer(timeout, () => finish(const ProbeSilence()));

  try {
    return await answer.future;
  } finally {
    retry.cancel();
    deadline.cancel();
    await events.cancel();
    socket.close();
  }
}

/// In the order `SendHandshakeInitiation` sends: `I1`–`I5`, `Jc` junk, then
/// the initiation behind its prefix.
Future<List<Uint8List>> _datagramsFor(
  NoiseInitiation initiation,
  AwgObfuscation obfuscation,
  Random random,
) async {
  final datagrams = <Uint8List>[
    for (final signature in obfuscation.signatures)
      renderAwgTags(signature, random: random),
  ];

  for (var index = 0; index < obfuscation.junkCount; index++) {
    // Exclusive at the top, as `JunkPackets` has it, magic headers are not.
    final span = obfuscation.junkMaxSize - obfuscation.junkMinSize;
    final size =
        obfuscation.junkMinSize + (span > 0 ? random.nextInt(span) : 0);
    if (size <= 0) continue;
    datagrams.add(
      Uint8List.fromList(<int>[
        for (var byte = 0; byte < size; byte++) random.nextInt(256),
      ]),
    );
  }

  final prefix = obfuscation.initiationJunk;
  final packet = Uint8List(prefix + initiationLength);
  for (var index = 0; index < prefix; index++) {
    packet[index] = random.nextInt(256);
  }
  packet.setRange(prefix, packet.length, initiation.message);
  if (obfuscation.protectsHeaders) {
    packet.setRange(
      prefix,
      packet.length,
      await _headerProtection(
        obfuscation.headerProtectionKey!,
        Uint8List.sublistView(packet, 0, _nonceLength),
        Uint8List.sublistView(packet, prefix),
      ),
    );
  }
  datagrams.add(packet);

  return datagrams;
}

/// A cookie reply counts: the server is there. The response is verified in
/// full, since the indices alone can be copied by anything on the path.
Future<bool> _isAnswer(
  Uint8List data,
  NoiseInitiation initiation,
  AwgObfuscation obfuscation,
) async {
  final response = await _messageAt(
    data,
    obfuscation.responseJunk,
    responseLength,
    obfuscation,
  );
  if (response != null &&
      obfuscation.responseHeader.contains(readLittleEndian32(response, 0)) &&
      readLittleEndian32(response, 8) == initiation.senderIndex &&
      await initiation.verifyResponse(response)) {
    return true;
  }

  final cookie = await _messageAt(
    data,
    obfuscation.cookieJunk,
    cookieReplyLength,
    obfuscation,
  );
  return cookie != null &&
      obfuscation.cookieHeader.contains(readLittleEndian32(cookie, 0)) &&
      readLittleEndian32(cookie, 4) == initiation.senderIndex;
}

/// `>=` because `RandomTrailers` appends a tail the receiver ignores.
Future<Uint8List?> _messageAt(
  Uint8List data,
  int prefix,
  int length,
  AwgObfuscation obfuscation,
) async {
  if (data.length < prefix + length) return null;
  final message = Uint8List.sublistView(data, prefix, prefix + length);
  if (!obfuscation.protectsHeaders) return Uint8List.fromList(message);
  // The nonce comes from the head of the datagram, where the sender took it.
  return _headerProtection(
    obfuscation.headerProtectionKey!,
    Uint8List.sublistView(data, 0, _nonceLength),
    message,
  );
}

/// Unauthenticated ChaCha20 at counter zero, as `HeaderProtectionCipher` does,
/// the same call protects and strips.
Future<Uint8List> _headerProtection(
  Uint8List key,
  Uint8List nonce,
  Uint8List bytes,
) async {
  final box = await Chacha20(macAlgorithm: MacAlgorithm.empty)
      .encrypt(bytes, secretKey: SecretKey(key), nonce: nonce);
  return Uint8List.fromList(box.cipherText);
}
