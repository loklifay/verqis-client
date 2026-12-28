import 'dart:math';
import 'dart:typed_data';

/// One element of an `I1`–`I5` signature packet. `amneziawg-go` reads only
/// these five spellings. Anything else stops the interface without saying why.
sealed class AwgTag {
  const AwgTag();

  int get size;

  String get wire;
}

/// `<b 0x...>` is bytes written as they are, where a signature carries the
/// header of the protocol it mimics.
final class AwgStaticBytes extends AwgTag {
  const AwgStaticBytes(this.bytes);

  final List<int> bytes;

  @override
  int get size => bytes.length;

  @override
  String get wire =>
      '<b 0x${bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()}>';
}

final class AwgRandomBytes extends AwgTag {
  const AwgRandomBytes(this.size);

  @override
  final int size;

  @override
  String get wire => '<r $size>';
}

/// `<rd n>` — random digits, which is what a decimal field of another protocol
/// looks like.
final class AwgRandomDigits extends AwgTag {
  const AwgRandomDigits(this.size);

  @override
  final int size;

  @override
  String get wire => '<rd $size>';
}

final class AwgRandomChars extends AwgTag {
  const AwgRandomChars(this.size);

  @override
  final int size;

  @override
  String get wire => '<rc $size>';
}

/// `<t>` — four bytes of UNIX time.
final class AwgTimestamp extends AwgTag {
  const AwgTimestamp();

  @override
  int get size => 4;

  @override
  String get wire => '<t>';
}

final RegExp _tag = RegExp(
  r'<(?:b 0x((?:[0-9a-fA-F]{2})+)|(r|rd|rc) (\d+)|(t))>',
);

/// Null when the text is not a tag chain. An empty parameter parses to an empty
/// list, meaning «send no such packet».
List<AwgTag>? parseAwgTags(String value) {
  final tags = <AwgTag>[];
  var rest = value.trim();

  while (rest.isNotEmpty) {
    final match = _tag.matchAsPrefix(rest);
    if (match == null) return null;
    rest = rest.substring(match.end);

    if (match.group(1) case final String hex) {
      tags.add(AwgStaticBytes(_bytesOf(hex)));
      continue;
    }
    if (match.group(4) != null) {
      tags.add(const AwgTimestamp());
      continue;
    }
    final size = int.parse(match.group(3)!);
    tags.add(switch (match.group(2)) {
      'r' => AwgRandomBytes(size),
      'rd' => AwgRandomDigits(size),
      _ => AwgRandomChars(size),
    });
  }

  return tags;
}

String formatAwgTags(Iterable<AwgTag> tags) =>
    tags.map((tag) => tag.wire).join();

int awgTagsSize(Iterable<AwgTag> tags) =>
    tags.fold(0, (total, tag) => total + tag.size);

/// The alphabets and the big-endian clock match `amneziawg-go`.
Uint8List renderAwgTags(
  Iterable<AwgTag> tags, {
  required Random random,
  DateTime? now,
}) {
  final packet = Uint8List(awgTagsSize(tags));
  var offset = 0;
  for (final tag in tags) {
    switch (tag) {
      case AwgStaticBytes(:final bytes):
        packet.setRange(offset, offset + bytes.length, bytes);
      case AwgRandomBytes(:final size):
        for (var index = 0; index < size; index++) {
          packet[offset + index] = random.nextInt(256);
        }
      case AwgRandomDigits(:final size):
        for (var index = 0; index < size; index++) {
          packet[offset + index] = _digits.codeUnitAt(random.nextInt(10));
        }
      case AwgRandomChars(:final size):
        for (var index = 0; index < size; index++) {
          packet[offset + index] = _letters.codeUnitAt(random.nextInt(52));
        }
      case AwgTimestamp():
        final seconds = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
        ByteData.view(packet.buffer, offset, 4).setUint32(0, seconds);
    }
    offset += tag.size;
  }
  return packet;
}

const String _digits = '0123456789';
const String _letters = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';

List<int> _bytesOf(String hex) => [
  for (var index = 0; index + 1 < hex.length; index += 2)
    int.parse(hex.substring(index, index + 2), radix: 16),
];
