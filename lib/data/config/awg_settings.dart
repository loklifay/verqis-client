import 'dart:convert';

import 'awg_tags.dart';
import 'config_keys.dart';
import 'json_read.dart';

/// Each leaves a tunnel that does not come up or carries nothing.
enum AwgSettingProblem {
  notANumber,

  notARange,

  rangeReversed,

  /// The engine could not tell two message types apart.
  headersOverlap,

  /// 32 bytes in base64, as `awg genkey` prints.
  notAKey,

  notTagged,

  /// Header protection takes its nonce from the first twelve bytes of every
  /// message, so an `S1`–`S4` below that, empty included, fails the whole set.
  paddingTooSmallForProtection,

  /// At or above a frame, the junk packet is fragmented, which defeats the
  /// obfuscation.
  junkPacketTooLarge,

  /// FreeBSD's `if_amn` prepends `S4` inside one mbuf and refuses the whole
  /// set above [freeBsdTransportJunkMax], so the interface never comes up.
  transportJunkTooLargeForFreeBsd;

  /// `amneziawg-go` fails the whole set. [notTagged] is not among them: this
  /// parser knows fewer tags than the engine does.
  bool get refusedByEngine => switch (this) {
    notANumber ||
    notARange ||
    rangeReversed ||
    headersOverlap ||
    notAKey ||
    paddingTooSmallForProtection => true,
    notTagged || junkPacketTooLarge || transportJunkTooLargeForFreeBsd => false,
  };
}

/// `AWG_PACKET_S4_MAX_SIZE` of `wireguard-amnezia-kmod`.
const int freeBsdTransportJunkMax = 160;

const int _ordinaryFrame = 1500;

const int _protectionNonce = 12;

const List<String> _wholeNumbers = [
  ConfigKeys.junkPacketCount,
  ConfigKeys.junkPacketMinSize,
  ConfigKeys.junkPacketMaxSize,
  ConfigKeys.initPacketJunkSize,
  ConfigKeys.responsePacketJunkSize,
  ConfigKeys.cookieReplyPacketJunkSize,
  ConfigKeys.transportPacketJunkSize,
];

/// In the order of the WireGuard types 1 to 4, which the engine keeps for an
/// unset one.
const List<String> _messageHeaders = [
  ConfigKeys.initPacketMagicHeader,
  ConfigKeys.responsePacketMagicHeader,
  ConfigKeys.underloadPacketMagicHeader,
  ConfigKeys.transportPacketMagicHeader,
];

const List<String> _ranges = [
  ..._messageHeaders,
  ConfigKeys.contentPaddingAddition,
  ConfigKeys.rekeyAfterTime,
  ConfigKeys.rekeyTimeout,
  ConfigKeys.rejectAfterTime,
  ConfigKeys.keepaliveTimeout,
  ConfigKeys.maxHandshakeAttempts,
];

const List<String> _signaturePackets = [
  ConfigKeys.specialJunk1,
  ConfigKeys.specialJunk2,
  ConfigKeys.specialJunk3,
  ConfigKeys.specialJunk4,
  ConfigKeys.specialJunk5,
];

const List<String> _protectionPaddings = [
  ConfigKeys.initPacketJunkSize,
  ConfigKeys.responsePacketJunkSize,
  ConfigKeys.cookieReplyPacketJunkSize,
  ConfigKeys.transportPacketJunkSize,
];

/// An empty value is a problem only as a padding under a header protection
/// key. [forFreeBsd] adds the limits of the FreeBSD kernel engine.
Map<String, AwgSettingProblem> validateAwgSettings(
  Map<String, Object?> settings, {
  bool forFreeBsd = false,
}) {
  final problems = <String, AwgSettingProblem>{};

  for (final key in _wholeNumbers) {
    final value = _value(settings, key);
    if (value.isEmpty) continue;
    if (int.tryParse(value) case final int number when number >= 0) {
      if (key == ConfigKeys.junkPacketMaxSize && number >= _ordinaryFrame) {
        problems[key] = AwgSettingProblem.junkPacketTooLarge;
      }
      if (forFreeBsd &&
          key == ConfigKeys.transportPacketJunkSize &&
          number > freeBsdTransportJunkMax) {
        problems[key] = AwgSettingProblem.transportJunkTooLargeForFreeBsd;
      }
    } else {
      problems[key] = AwgSettingProblem.notANumber;
    }
  }

  for (final key in _ranges) {
    if (_rangeProblem(_value(settings, key)) case final problem?) {
      problems[key] = problem;
    }
  }
  _flagOverlappingHeaders(settings, problems);

  final minimum = int.tryParse(_value(settings, ConfigKeys.junkPacketMinSize));
  final maximum = int.tryParse(_value(settings, ConfigKeys.junkPacketMaxSize));
  if (minimum != null && maximum != null && minimum > maximum) {
    problems.putIfAbsent(
      ConfigKeys.junkPacketMaxSize,
      () => AwgSettingProblem.rangeReversed,
    );
  }

  for (final key in _signaturePackets) {
    if (!_isTagged(_value(settings, key))) {
      problems[key] = AwgSettingProblem.notTagged;
    }
  }

  final protection = _value(settings, ConfigKeys.headerProtectionKey);
  if (protection.isNotEmpty) {
    if (!_isKey(protection)) {
      problems[ConfigKeys.headerProtectionKey] = AwgSettingProblem.notAKey;
    }
    for (final key in _protectionPaddings) {
      final value = _value(settings, key);
      final padding = value.isEmpty ? 0 : int.tryParse(value);
      if (padding != null && padding < _protectionNonce) {
        problems.putIfAbsent(
          key,
          () => AwgSettingProblem.paddingTooSmallForProtection,
        );
      }
    }
  }

  return problems;
}

void _flagOverlappingHeaders(
  Map<String, Object?> settings,
  Map<String, AwgSettingProblem> problems,
) {
  final headers = <({String key, int low, int high, bool stated})>[];
  for (final (index, key) in _messageHeaders.indexed) {
    final value = _value(settings, key);
    if (value.isEmpty) {
      headers.add((key: key, low: index + 1, high: index + 1, stated: false));
    } else if (_ends(value) case (:final low, :final high) when low <= high) {
      headers.add((key: key, low: low, high: high, stated: true));
    }
  }
  for (final (index, left) in headers.indexed) {
    for (final right in headers.skip(index + 1)) {
      if (left.low > right.high || right.low > left.high) continue;
      for (final header in [left, right]) {
        if (header.stated) {
          problems.putIfAbsent(
            header.key,
            () => AwgSettingProblem.headersOverlap,
          );
        }
      }
    }
  }
}

AwgSettingProblem? _rangeProblem(String value) {
  if (value.isEmpty) return null;
  return switch (_ends(value)) {
    null => AwgSettingProblem.notARange,
    (:final low, :final high) when low > high =>
      AwgSettingProblem.rangeReversed,
    _ => null,
  };
}

/// Each end is a 32-bit half of one word.
const int _widestEnd = 0xFFFFFFFF;

final RegExp _digits = RegExp(r'^\d{1,10}$');

/// Parsed exactly as the engine does: a space beside the dash is refused at
/// connect time.
({int low, int high})? _ends(String value) {
  final parts = value.split('-');
  if (parts.length > 2 || !parts.every(_digits.hasMatch)) return null;
  final low = int.parse(parts.first);
  final high = int.parse(parts.last);
  if (low > _widestEnd || high > _widestEnd) return null;
  return (low: low, high: high);
}

bool _isKey(String value) {
  try {
    return base64Decode(value).length == 32;
  } on FormatException {
    return false;
  }
}

bool _isTagged(String value) => parseAwgTags(value) != null;

String _value(Map<String, Object?> settings, String key) =>
    (readString(settings, key) ?? '').trim();

/// Values the engine accepts that make a working tunnel misbehave later, read
/// off `amneziawg-go` 3.1 `device/timers.go` and `device/send.go`.
enum AwgSettingWarning {
  /// A key stops sending at the top of `RejectAfterTime`. A rekey drawn after
  /// that leaves the session dead.
  rekeyAfterExpiry,

  /// The refresh point `RejectAfterTime − KeepaliveTimeout − RekeyTimeout`
  /// clamps at zero, and then every received packet asks for a handshake.
  refreshWindowCollapsed,

  /// «Stopped hearing back» fires after `KeepaliveTimeout + RekeyTimeout`, too
  /// late if that outlives the key.
  silenceNoticedTooLate,

  /// The peer gives up after `MaxHandshakeAttempts × RekeyTimeout`. Far under
  /// upstream's ninety seconds that abandons a merely lossy link.
  handshakeGivesUpEarly,

  /// With random trailers upstream reads a transport as a handshake whenever
  /// its ciphertext at S1–S3 falls into H1–H3 (amneziawg-go #186), and drops
  /// it. The engine here is patched, the server usually is not.
  trailersTakenForHandshake,
}

const List<(String, String)> _handshakeHeaders = [
  (ConfigKeys.initPacketMagicHeader, ConfigKeys.initPacketJunkSize),
  (ConfigKeys.responsePacketMagicHeader, ConfigKeys.responsePacketJunkSize),
  (ConfigKeys.underloadPacketMagicHeader, ConfigKeys.cookieReplyPacketJunkSize),
];

/// One transport in a thousand. The generator draws widths of 48 at most.
const int _tolerableHandshakeShare = 1000;

const int _headerSpace = 0x100000000;

/// A third of upstream's 90-second `RekeyAttemptTime`, low enough not to flag
/// the original's own sets.
const int _shortestRetryWindow = 30;

/// Warnings are shown but do not block saving, unlike [validateAwgSettings].
Map<String, AwgSettingWarning> warnAboutAwgSettings(
  Map<String, Object?> settings,
) {
  final rekeyAfter = _bounds(settings, ConfigKeys.rekeyAfterTime);
  final rejectAfter = _bounds(settings, ConfigKeys.rejectAfterTime);
  final rekeyTimeout = _bounds(settings, ConfigKeys.rekeyTimeout);
  final keepalive = _bounds(settings, ConfigKeys.keepaliveTimeout);
  final attempts = _bounds(settings, ConfigKeys.maxHandshakeAttempts);

  final warnings = <String, AwgSettingWarning>{};

  if (rekeyAfter != null &&
      rejectAfter != null &&
      rekeyAfter.high >= rejectAfter.high) {
    warnings[ConfigKeys.rekeyAfterTime] = AwgSettingWarning.rekeyAfterExpiry;
  }

  if (rejectAfter != null &&
      keepalive != null &&
      rekeyTimeout != null &&
      rejectAfter.low <= keepalive.low + rekeyTimeout.low) {
    warnings[ConfigKeys.rejectAfterTime] =
        AwgSettingWarning.refreshWindowCollapsed;
  }

  if (rejectAfter != null &&
      keepalive != null &&
      rekeyTimeout != null &&
      keepalive.high + rekeyTimeout.high >= rejectAfter.low) {
    warnings.putIfAbsent(
      ConfigKeys.keepaliveTimeout,
      () => AwgSettingWarning.silenceNoticedTooLate,
    );
  }

  if (attempts != null &&
      rekeyTimeout != null &&
      attempts.low * rekeyTimeout.low < _shortestRetryWindow) {
    warnings[ConfigKeys.maxHandshakeAttempts] =
        AwgSettingWarning.handshakeGivesUpEarly;
  }

  if (awgSwitchOn(settings, ConfigKeys.randomTrailers)) {
    final transportPadding = _padding(
      settings,
      ConfigKeys.transportPacketJunkSize,
    );
    final widths = <String, int>{
      for (final (header, padding) in _handshakeHeaders)
        if (_padding(settings, padding) != transportPadding)
          if (_bounds(settings, header) case final ends?)
            header: ends.high - ends.low + 1,
    };
    final share = widths.values.fold(0, (sum, width) => sum + width);
    if (share * _tolerableHandshakeShare >= _headerSpace) {
      final widest = widths.entries.reduce((a, b) => b.value > a.value ? b : a);
      warnings[widest.key] = AwgSettingWarning.trailersTakenForHandshake;
    }
  }

  return warnings;
}

/// As the engine reads a switch: anything but empty, `off`, `false` or `0`.
bool awgSwitchOn(Map<String, Object?> settings, String key) =>
    switch (_value(settings, key).toLowerCase()) {
      '' || 'off' || 'false' || '0' => false,
      _ => true,
    };

/// Empty is 0, as the engine reads it. Null when malformed.
int? _padding(Map<String, Object?> settings, String key) {
  final value = _value(settings, key);
  return value.isEmpty ? 0 : int.tryParse(value);
}

/// Null when empty or malformed. Malformed is [validateAwgSettings]'s business.
({int low, int high})? _bounds(Map<String, Object?> settings, String key) {
  final value = _value(settings, key);
  if (value.isEmpty) return null;
  return switch (_ends(value)) {
    final ends? when ends.low <= ends.high => ends,
    _ => null,
  };
}
