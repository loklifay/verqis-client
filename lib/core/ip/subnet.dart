import 'dart:io';
import 'dart:typed_data';

final RegExp _allowedIps = RegExp(r'AllowedIPs\s*=\s*(\d+\.\d+\.\d+\.\d+)');

List<String> parseAllowedIps(String config) => [
  for (final match in _allowedIps.allMatches(config))
    if (match.group(1) case final String address) address,
];

/// Null when the subnet is full. Walks as the original, which allocates on the
/// same server: one past the file's last peer, `.254` +3, `.255` +2, the gaps
/// only past the subnet's end. [heldAddresses] have no peer and are skipped.
String? nextClientAddress({
  required String subnetAddress,
  required String subnetCidr,
  required List<String> takenAddresses,
  Set<String> heldAddresses = const {},
}) {
  final base = parseIpv4(subnetAddress);
  if (base == null) return null;
  final prefix = int.tryParse(subnetCidr);
  if (prefix == null || prefix < 0 || prefix > 32) return null;

  final mask = prefix == 0 ? 0 : (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF;
  final network = base & mask;
  final broadcast = network | (~mask & 0xFFFFFFFF);

  final taken = <int>{
    base,
    for (final address in takenAddresses)
      if (parseIpv4(address) case final int value) value,
  };
  final held = <int>{
    for (final address in heldAddresses)
      if (parseIpv4(address) case final int value) value,
  };

  final last = takenAddresses.isEmpty ? subnetAddress : takenAddresses.last;
  var walked = _following(parseIpv4(last) ?? base);
  while (held.contains(walked)) {
    walked = _following(walked);
  }
  if (walked > network && walked < broadcast && !taken.contains(walked)) {
    return formatIpv4(walked);
  }

  return _lowestFree(network, broadcast, {...taken, ...held});
}

int _following(int address) =>
    address +
    switch (address & 0xFF) {
      254 => 3,
      255 => 2,
      _ => 1,
    };

/// Walks the gaps between taken addresses, not the whole range.
String? _lowestFree(int network, int broadcast, Set<int> taken) {
  final sorted =
      taken.where((value) => value > network && value < broadcast).toList()
        ..sort();

  var candidate = network + 1;
  for (final value in sorted) {
    while (candidate < value) {
      if (_isUsable(candidate)) return formatIpv4(candidate);
      candidate++;
    }
    if (candidate == value) candidate = value + 1;
  }
  while (candidate < broadcast) {
    if (_isUsable(candidate)) return formatIpv4(candidate);
    candidate++;
  }
  return null;
}

/// The original never hands out `.0` or `.255`.
bool _isUsable(int value) => (value & 0xFF) != 0 && (value & 0xFF) != 255;

int? parseIpv4(String address) {
  final parts = address.trim().split('.');
  if (parts.length != 4) return null;
  var value = 0;
  for (final part in parts) {
    final octet = int.tryParse(part);
    if (octet == null || octet < 0 || octet > 255) return null;
    value = (value << 8) | octet;
  }
  return value;
}

String formatIpv4(int value) =>
    '${(value >> 24) & 0xFF}.${(value >> 16) & 0xFF}'
    '.${(value >> 8) & 0xFF}.${value & 0xFF}';

/// Numeric order: unparsable falls back to text, IPv4 before IPv6, then bytes,
/// then the shorter prefix first.
int compareAddresses(String first, String second) {
  final left = _bytesOf(first);
  final right = _bytesOf(second);
  if (left == null || right == null) return first.compareTo(second);
  if (left.length != right.length) return left.length.compareTo(right.length);

  for (var index = 0; index < left.length; index++) {
    final byte = left[index].compareTo(right[index]);
    if (byte != 0) return byte;
  }
  return _prefixOf(
    first,
    left.length * 8,
  ).compareTo(_prefixOf(second, right.length * 8));
}

List<int>? _bytesOf(String value) =>
    InternetAddress.tryParse(value.split('/').first.trim())?.rawAddress;

int _prefixOf(String value, int full) {
  final parts = value.split('/');
  if (parts.length != 2) return full;
  return int.tryParse(parts[1].trim()) ?? full;
}

/// Both families: silently skipping IPv6 would be a way around the policy.
bool cidrContains(String cidr, String address) {
  final parts = cidr.split('/');
  final network = InternetAddress.tryParse(parts.first);
  final target = InternetAddress.tryParse(address.split('/').first);
  if (network == null || target == null) return false;
  if (network.type != target.type) return false;

  final full = network.rawAddress.length * 8;
  final prefix = parts.length == 2 ? int.tryParse(parts[1]) ?? full : full;
  if (prefix < 0 || prefix > full) return false;

  final networkBytes = network.rawAddress;
  final targetBytes = target.rawAddress;
  for (var index = 0; index * 8 < prefix; index++) {
    final bits = prefix - index * 8;
    final mask = bits >= 8 ? 0xFF : (0xFF << (8 - bits)) & 0xFF;
    if ((networkBytes[index] & mask) != (targetBytes[index] & mask)) {
      return false;
    }
  }
  return true;
}

/// [prefixes] less every one of [holes], each family on its own. A prefix is
/// cut into the fewest pieces that leave the hole out, the widest first.
List<String> subtractCidrs(Iterable<String> prefixes, Iterable<String> holes) {
  final taken = [for (final hole in holes) ?_Block.parse(hole)];
  return [
    for (final prefix in prefixes)
      if (_Block.parse(prefix) case final block?)
        for (final piece in taken.fold(
          [block],
          (pieces, hole) => [
            for (final piece in pieces) ...piece.without(hole),
          ],
        ))
          piece.cidr
      else
        prefix,
  ];
}

final class _Block {
  const _Block(this.start, this.width, this.bits);

  final BigInt start;
  final int width;
  final int bits;

  static _Block? parse(String cidr) {
    final parts = cidr.split('/');
    final address = InternetAddress.tryParse(parts.first.trim());
    if (address == null) return null;
    final bits = address.rawAddress.length * 8;
    final width = parts.length == 2 ? int.tryParse(parts[1].trim()) : bits;
    if (width == null || width < 0 || width > bits) return null;
    final value = address.rawAddress.fold(
      BigInt.zero,
      (value, byte) => (value << 8) | BigInt.from(byte),
    );
    return _Block(value >> (bits - width) << (bits - width), width, bits);
  }

  bool holds(_Block other) =>
      other.bits == bits &&
      other.width >= width &&
      other.start >> (bits - width) == start >> (bits - width);

  List<_Block> without(_Block hole) {
    if (hole.holds(this)) return const [];
    if (!holds(hole)) return [this];
    final lower = _Block(start, width + 1, bits);
    final upper = _Block(
      start + (BigInt.one << (bits - width - 1)),
      width + 1,
      bits,
    );
    return lower.holds(hole)
        ? [upper, ...lower.without(hole)]
        : [lower, ...upper.without(hole)];
  }

  String get cidr {
    final bytes = Uint8List(bits ~/ 8);
    var value = start;
    for (var index = bytes.length - 1; index >= 0; index--) {
      bytes[index] = (value & BigInt.from(0xFF)).toInt();
      value >>= 8;
    }
    return '${InternetAddress.fromRawAddress(bytes).address}/$width';
  }
}
