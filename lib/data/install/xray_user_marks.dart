import 'dart:convert';

import '../config/json_read.dart';

/// Kept in the client's entry as the app's record: the core ignores it and
/// takes the mark from the outbound [routeXrayUserMarks] builds.
const String xrayUserMarkKey = 'fwmark';

/// Lower marks belong to the machine: Docker, WireGuard and the patches.
const int _firstXrayUserMark = 1000000000;

/// `sockopt.mark` is an int32.
const int _lastXrayUserMark = 0x7FFFFFFF;

const String _markTagPrefix = 'mark-';

/// Gives every client a unique mark and returns whether anything changed.
/// Only an int counts: a string mark would take the whole inbound down.
bool markXrayUsers(List<Object?> clients) {
  final taken = <int>{};
  final unmarked = <Map<String, Object?>>[];
  for (final client in clients) {
    if (client is! Map<String, Object?>) continue;
    final mark = client[xrayUserMarkKey];
    if (mark is int &&
        mark >= _firstXrayUserMark &&
        mark <= _lastXrayUserMark &&
        taken.add(mark)) {
      continue;
    }
    unmarked.add(client);
  }

  var next = _firstXrayUserMark;
  for (final client in unmarked) {
    while (taken.contains(next)) {
      next += 1;
    }
    taken.add(next);
    client[xrayUserMarkKey] = next;
  }
  return unmarked.isNotEmpty;
}

/// Each marked client gets an email to be routed by and a copy of the first
/// `freedom` outbound that puts its mark on the sockets. Rules of other origins
/// stay ahead. Returns whether the document changed.
bool routeXrayUserMarks(Map<String, Object?> document) {
  final before = jsonEncode(document);

  final marks = <(String, int)>[];
  final inbound = readObjectList(document, 'inbounds').firstOrNull;
  final clients = inbound == null
      ? null
      : readObject(inbound, 'settings')['clients'];
  for (final client in clients is List<Object?> ? clients : const <Object?>[]) {
    if (client is! Map<String, Object?>) continue;
    final mark = client[xrayUserMarkKey];
    final id = readString(client, 'id');
    if (mark is! int || id == null) continue;
    final email = readString(client, 'email');
    if (email == null) client['email'] = id;
    marks.add((email ?? id, mark));
  }

  final outbounds = readObjectList(document, 'outbounds');
  final base = outbounds
      .where(
        (outbound) => outbound['protocol'] == 'freedom' && !_isMarked(outbound),
      )
      .firstOrNull;
  if (base == null) return jsonEncode(document) != before;

  document['outbounds'] = <Object?>[
    for (final outbound in outbounds)
      if (!_isMarked(outbound)) outbound,
    for (final (_, mark) in marks) _markedCopy(base, mark),
  ];

  final routing = readObject(document, 'routing');
  final rules = [
    for (final rule in readObjectList(routing, 'rules'))
      if (!_routesMark(rule)) rule,
    for (final (email, mark) in marks)
      <String, Object?>{
        'user': <String>[email],
        'outboundTag': '$_markTagPrefix$mark',
      },
  ];
  if (rules.isNotEmpty || document.containsKey('routing')) {
    document['routing'] = <String, Object?>{...routing, 'rules': rules};
  }
  return jsonEncode(document) != before;
}

bool _isMarked(Map<String, Object?> outbound) =>
    isXrayUserMarkTag(readString(outbound, 'tag'));

bool isXrayUserMarkTag(String? tag) => tag?.startsWith(_markTagPrefix) ?? false;

bool _routesMark(Map<String, Object?> rule) =>
    readString(rule, 'outboundTag')?.startsWith(_markTagPrefix) ?? false;

Map<String, Object?> _markedCopy(Map<String, Object?> base, int mark) {
  final copy = jsonObjectCopy(base);
  final stream = readObject(copy, 'streamSettings');
  copy['tag'] = '$_markTagPrefix$mark';
  copy['streamSettings'] = <String, Object?>{
    ...stream,
    'sockopt': <String, Object?>{
      ...readObject(stream, 'sockopt'),
      'mark': mark,
    },
  };
  return copy;
}
