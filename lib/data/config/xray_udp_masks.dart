import 'dart:convert';
import 'dart:math';

import 'json_read.dart';

const String _hop = 'udphop';

/// The core refuses a shorter one.
const int _shortestHop = 5;

/// Hopping over [ports], every [interval] seconds: a number or a range such as
/// `10-20`. The core's own 30 stands where it is absent or unreadable.
Map<String, Object?> udpHopMask(String ports, {Object? interval}) {
  final bounds = [
    for (final bound in '${interval ?? ''}'.split('-'))
      ?int.tryParse(bound.trim()),
  ].map((seconds) => max(seconds, _shortestHop)).toList();
  return <String, Object?>{
    'type': _hop,
    'settings': <String, Object?>{
      'mode': 'intervalRemote',
      'remotePorts': ports,
      'interval': ?switch (bounds) {
        [final seconds] => seconds,
        [final from, final to] => '$from-${max(from, to)}',
        _ => null,
      },
    },
  };
}

/// [document] with every outbound's port hopping as the last of its UDP masks.
/// The core reverses the list, so a mask that owns the socket is only taken
/// last ("incorrect index" at the dial, never at `Validate`).
Map<String, Object?> withUdpHopMasks(Map<String, Object?> document) {
  final outbounds = document['outbounds'];
  if (outbounds is! List) return document;
  final fixed = [
    for (final outbound in outbounds)
      if (outbound is Map<String, Object?>)
        _reordered(_hopAsMask(outbound))
      else
        outbound,
  ];
  var changed = false;
  for (final (index, outbound) in outbounds.indexed) {
    changed |= !identical(outbound, fixed[index]);
  }
  return changed
      ? <String, Object?>{...document, 'outbounds': fixed}
      : document;
}

/// [withUdpHopMasks] over a stored document. [text] comes back as is unless it
/// changed.
String withUdpHopMasksIn(String text) {
  if (!text.toLowerCase().contains(_hop)) return text;
  final decoded = decodeJsonObject(text);
  if (decoded == null) return text;
  final fixed = withUdpHopMasks(decoded);
  return identical(fixed, decoded) ? text : jsonEncode(fixed);
}

const String _quicParams = 'quicParams';
const String _hysteriaSettings = 'hysteriaSettings';

/// Hopping as cores before v26.9.9 took it: `quicParams.udpHop`, and before it
/// `hysteriaSettings.udphop`. The core passes both over in silence.
Map<String, Object?> _hopAsMask(Map<String, Object?> outbound) {
  final stream = readObject(outbound, 'streamSettings');
  final finalmask = readObject(stream, 'finalmask');
  final quic = readObject(finalmask, _quicParams);
  final hysteria = readObject(stream, _hysteriaSettings);
  final inQuic = readObject(quic, 'udpHop');
  final inHysteria = readObject(hysteria, _hop);
  final ports =
      readString(inQuic, 'ports') ??
      readString(inHysteria, 'port') ??
      readString(inHysteria, 'ports');
  if (ports == null) return outbound;

  final masks = readObjectList(finalmask, 'udp');
  final keptQuic = Map<String, Object?>.of(quic)..remove('udpHop');
  return <String, Object?>{
    ...outbound,
    'streamSettings': <String, Object?>{
      ...stream,
      if (hysteria.isNotEmpty)
        _hysteriaSettings: Map<String, Object?>.of(hysteria)..remove(_hop),
      'finalmask': <String, Object?>{
        for (final MapEntry(:key, :value) in finalmask.entries)
          if (key != _quicParams) key: value,
        if (keptQuic.isNotEmpty) _quicParams: keptQuic,
        'udp': <Object?>[
          ...masks,
          if (!masks.any(_isHop))
            udpHopMask(
              ports,
              interval: inQuic['interval'] ?? inHysteria['interval'],
            ),
        ],
      },
    },
  };
}

bool _isHop(Object? mask) =>
    mask is Map<String, Object?> && readString(mask, 'type') == _hop;

Map<String, Object?> _reordered(Map<String, Object?> outbound) {
  final stream = readObject(outbound, 'streamSettings');
  final finalmask = readObject(stream, 'finalmask');
  final masks = finalmask['udp'];
  if (masks is! List) return outbound;
  final firstHop = masks.indexWhere(_isHop);
  if (firstHop < 0 || masks.skip(firstHop).every(_isHop)) return outbound;

  return <String, Object?>{
    ...outbound,
    'streamSettings': <String, Object?>{
      ...stream,
      'finalmask': <String, Object?>{
        ...finalmask,
        'udp': [
          ...masks.where((mask) => !_isHop(mask)),
          ...masks.where(_isHop),
        ],
      },
    },
  };
}
