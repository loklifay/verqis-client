import 'dart:convert';
import 'dart:isolate';

import 'package:meta/meta.dart';

import '../../core/digest.dart';
import '../../core/errors.dart';
import '../../core/https_url.dart';
import '../../core/result.dart';
import '../../core/text/base64_text.dart';
import '../../domain/server/server.dart';
import '../../domain/server/subscription.dart';
import '../config/config_import.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/server_codec.dart';
import '../config/xray_balancer.dart';
import '../config/xray_links.dart';
import 'outline_key.dart';

/// A server read out of a subscription, with a throwaway id.
@immutable
final class SubscribedServer {
  const SubscribedServer({required this.server, required this.identity});

  final Server server;

  /// A digest of the connection parameters, so the same server is found
  /// again however the provider renames it.
  final String identity;
}

/// What the provider says about the subscription besides its servers.
@immutable
final class SubscriptionMeta {
  const SubscriptionMeta({
    this.title,
    this.usage,
    this.updateHours,
    this.supportUrl,
    this.webPageUrl,
    this.announce,
    this.announceUrl,
    this.refreshesOnLaunch = false,
    this.fallbackUrl,
    this.rulesUrl,
    this.happRouting,
    this.refusal,
    this.deviceRefusal,
    this.notice,
  });

  final String? title;
  final SubscriptionUsage? usage;
  final int? updateHours;
  final String? supportUrl;
  final String? webPageUrl;
  final String? announce;
  final String? announceUrl;

  /// `update-always`: fetched at every start of the application.
  final bool refreshesOnLaunch;

  /// Where to ask when this address does not answer.
  final String? fallbackUrl;

  /// Where the provider's rule set is, by `verqis-rules`.
  final String? rulesUrl;

  /// A `happ://routing/...` link, by the `routing` header or a line of the
  /// body. [rulesUrl] wins over it.
  final String? happRouting;

  /// The provider's own reason for serving nothing.
  final OutlineRefusal? refusal;

  /// What the `x-hwid-*` headers of a panel counting devices say.
  final DeviceRefusal? deviceRefusal;

  /// The names of placeholder entries, the panel's words where a server would be.
  final String? notice;
}

/// Why a panel counting devices serves nothing, by its `x-hwid-*` headers.
enum DeviceRefusal {
  limitReached,
  idMissing,

  /// Only `x-hwid-limit`, which names neither.
  unnamed,
}

@immutable
final class ParsedSubscription {
  const ParsedSubscription({
    required this.servers,
    required this.skipped,
    required this.meta,
  });

  final List<SubscribedServer> servers;
  final List<SkippedNode> skipped;
  final SubscriptionMeta meta;
}

/// [parseSubscription] on an isolate of its own past [parsedApartFrom]
/// characters.
Future<ParsedSubscription> parseSubscriptionApart(
  String body, {
  Map<String, String> headers = const {},
}) async => body.length < parsedApartFrom
    ? parseSubscription(body, headers: headers)
    : Isolate.run(() => parseSubscription(body, headers: headers));

/// A hundred links this long already take most of a frame to read.
const int parsedApartFrom = 8 * 1024;

/// Base64 or plain lines of links, a JSON document or a list of them, an
/// Outline key in YAML, or one WireGuard/AmneziaWG `.conf`. Headers win over
/// the body's `#key: value` and over SIP008's usage.
ParsedSubscription parseSubscription(
  String body, {
  Map<String, String> headers = const {},
}) {
  final text = body.trim();
  final lines = <String>[];
  final servers = <SubscribedServer>[];
  final skipped = <SkippedNode>[];
  _Said said = (usage: null, refusal: null);

  if (text.startsWith('[') || text.startsWith('{')) {
    said = _readDocuments(text, servers, skipped);
  } else if (text.contains('[Interface]')) {
    _readOne(text, null, servers, skipped);
  } else if (_outlineYaml.hasMatch(text)) {
    final document = readYamlDocument(text) ?? const <String, Object?>{};
    said = _readOutline(document, readOutlineKey(document), servers, skipped);
  } else {
    lines.addAll(_linesOf(text));
    for (final line in lines) {
      _readLine(line, servers, skipped);
    }
  }

  final fromBody = _metaOf(lines);
  final placeholders = [
    for (final entry in servers)
      if (_isPlaceholder(entry.server)) entry.server.name,
  ];
  servers.removeWhere((entry) => _isPlaceholder(entry.server));
  return ParsedSubscription(
    servers: _distinct(servers),
    skipped: skipped,
    meta: SubscriptionMeta(
      title: _text(headers['profile-title']) ?? fromBody['profile-title'],
      usage: usageOfHeaders(headers) ?? said.usage,
      updateHours: int.tryParse(
        (headers['profile-update-interval'] ??
                fromBody['profile-update-interval'] ??
                '')
            .trim(),
      ),
      supportUrl: _link(headers['support-url'] ?? fromBody['support-url']),
      webPageUrl: _link(
        headers['profile-web-page-url'] ?? fromBody['profile-web-page-url'],
      ),
      announce: _announce(headers['announce'] ?? fromBody['announce']),
      announceUrl: _link(headers['announce-url'] ?? fromBody['announce-url']),
      refreshesOnLaunch:
          (headers['update-always'] ?? fromBody['update-always'])
              ?.trim()
              .toLowerCase() ==
          'true',
      fallbackUrl: _link(
        _text(headers['fallback-url']) ?? fromBody['fallback-url'],
      ),
      rulesUrl: _link(headers['verqis-rules']),
      happRouting: _happRouting(headers['routing']) ?? _happRoutingOf(lines),
      refusal: said.refusal,
      deviceRefusal: _deviceRefusal(headers),
      notice: _notice(placeholders),
    ),
  );
}

/// Panels write entries named with a message where they serve no server, as to
/// an expired user: Remnawave at `0.0.0.0:1`, CELERITY at `127.0.0.1:1`, `.2`...
bool _isPlaceholder(Server server) =>
    server.hostName == '0.0.0.0' || server.hostName.startsWith('127.0.0.');

String? _notice(List<String> names) {
  final text = [
    for (final name in names)
      if (name.trim() case final line when line.isNotEmpty) line,
  ].join('\n');
  return text.isEmpty ? null : _capped(text);
}

DeviceRefusal? _deviceRefusal(Map<String, String> headers) {
  bool said(String key) => headers[key]?.trim().toLowerCase() == 'true';
  if (said('x-hwid-max-devices-reached') ||
      headers['x-device-error']?.trim().toLowerCase() == 'limit_reached') {
    return DeviceRefusal.limitReached;
  }
  if (said('x-hwid-not-supported')) return DeviceRefusal.idMissing;
  if (said('x-hwid-limit')) return DeviceRefusal.unnamed;
  return null;
}

typedef _Said = ({SubscriptionUsage? usage, OutlineRefusal? refusal});

/// The first key of an Outline tunnel, error or legacy object opens the text,
/// after any comments.
final RegExp _outlineYaml = RegExp(
  r'^(?:\s*(?:#.*)?\n)*(transport|error|server|server_port|method|password|prefix)\s*:',
);

/// The whole body as base64 when it decodes to links, else the text itself.
List<String> _linesOf(String text) {
  final source = text.contains('://') ? text : (base64Text(text) ?? text);
  return [
    for (final line in const LineSplitter().convert(source))
      if (line.trim().isNotEmpty) line.trim(),
  ];
}

String? _happRouting(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || !trimmed.toLowerCase().startsWith('happ://routing/')) {
    return null;
  }
  return trimmed;
}

String? _happRoutingOf(List<String> lines) {
  for (final line in lines) {
    if (_happRouting(line) case final String link) return link;
  }
  return null;
}

/// Routing profiles ride in the body too, they are not servers.
bool _isRouting(String line) =>
    line.contains('://routing/') ||
    line.contains('://autorouting/') ||
    line.contains('://onadd/');

void _readLine(
  String line,
  List<SubscribedServer> servers,
  List<SkippedNode> skipped,
) {
  if (line.startsWith('#') || _isRouting(line)) return;
  final scheme = line.contains('://')
      ? line.substring(0, line.indexOf('://')).toLowerCase()
      : '';
  if (scheme == 'awg' || scheme == 'amneziawg') {
    final hash = line.indexOf('#');
    final payload = line.substring(
      scheme.length + 3,
      hash < 0 ? line.length : hash,
    );
    final conf = base64Text(payload);
    final name = hash < 0 ? null : _fragment(line.substring(hash + 1));
    if (conf == null) {
      skipped.add(SkippedNode(name: name ?? scheme, failure: _malformed));
      return;
    }
    _readOne(conf, name, servers, skipped);
    return;
  }
  _readOne(line, null, servers, skipped);
}

void _readOne(
  String text,
  String? name,
  List<SubscribedServer> servers,
  List<SkippedNode> skipped,
) {
  switch (importConfigFromText(text)) {
    case Success(:final value):
      final server = name == null
          ? value.server
          : value.server.copyWith(name: name);
      servers.add(
        SubscribedServer(server: server, identity: _identity(server)),
      );
    case Failure(:final failure):
      skipped.add(
        SkippedNode(name: name ?? _nameOf(text), failure: _why(failure)),
      );
  }
}

/// A document that is one server, or that balances several, stays whole. One
/// that only lists several is split into its servers. Shadowsocks comes as
/// SIP008 with its usage, or as an Outline key, perhaps with a refusal.
_Said _readDocuments(
  String text,
  List<SubscribedServer> servers,
  List<SkippedNode> skipped,
) {
  const nothing = (usage: null, refusal: null);
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    skipped.add(const SkippedNode(name: 'JSON', failure: _malformed));
    return nothing;
  }
  if (decoded case final Map<String, Object?> document
      when !document.containsKey('outbounds')) {
    if (document['servers'] case final List<Object?> list) {
      for (final server in list) {
        if (server is Map<String, Object?>) {
          _readSip008(server, servers, skipped);
        }
      }
      return (usage: _sip008Usage(document), refusal: null);
    }
    if (readOutlineKey(document) case final key?) {
      return _readOutline(document, key, servers, skipped);
    }
  }
  final documents = switch (decoded) {
    final List<Object?> list => [
      for (final item in list)
        if (item is Map<String, Object?>) item,
    ],
    final Map<String, Object?> one => [one],
    _ => const <Map<String, Object?>>[],
  };
  for (final document in documents) {
    final title = readString(document, 'remarks');
    final proxies = [
      for (final outbound in readObjectList(document, 'outbounds'))
        if (_proxyProtocols.contains(readString(outbound, 'protocol')))
          outbound,
    ];
    if (proxies.length == 1 || xrayBalancerTagOf(document) != null) {
      _readOne(jsonEncode(document), title, servers, skipped);
      continue;
    }
    for (final outbound in proxies) {
      final tag = readString(outbound, 'tag');
      final name = [?title, ?tag].join(' · ');
      final link = xrayLinkOfOutbound(outbound);
      _readOne(
        jsonEncode(link.document),
        name.isEmpty ? link.hostName : name,
        servers,
        skipped,
      );
    }
  }
  return nothing;
}

/// A SIP008 server is the legacy Outline object with a name and perhaps
/// a plugin, which an XRay outbound cannot carry.
void _readSip008(
  Map<String, Object?> server,
  List<SubscribedServer> servers,
  List<SkippedNode> skipped,
) {
  final name =
      readString(server, 'remarks') ??
      readString(server, 'server') ??
      'Shadowsocks';
  if (readString(server, 'plugin') case final plugin?) {
    skipped.add(
      SkippedNode(
        name: name,
        failure: ConfigFailure(
          ConfigFailureReason.shadowsocksPlugin,
          detail: plugin,
        ),
      ),
    );
    return;
  }
  _readOutline(server, readOutlineKey(server), servers, skipped, name: name);
}

/// Read through the `ss://` link it amounts to, so a server here is the same
/// server as one pasted as a link. [key] is the reading of [document].
_Said _readOutline(
  Map<String, Object?> document,
  OutlineKey? key,
  List<SubscribedServer> servers,
  List<SkippedNode> skipped, {
  String? name,
}) {
  final label = name ?? readString(document, 'server') ?? 'Outline';
  switch (key) {
    case OutlineServer(:final link):
      _readOne(link, name, servers, skipped);
    case final OutlineRefusal refusal:
      return (usage: null, refusal: refusal);
    case OutlineUnsupported(:final failure):
      skipped.add(SkippedNode(name: label, failure: failure));
    case null:
      skipped.add(SkippedNode(name: label, failure: _malformed));
  }
  return (usage: null, refusal: null);
}

/// SIP008 has no split by direction, and no `bytes_remaining` means no cap.
SubscriptionUsage? _sip008Usage(Map<String, Object?> document) {
  final used = readInt(document, 'bytes_used');
  if (used == null) return null;
  final remaining = readInt(document, 'bytes_remaining');
  return SubscriptionUsage(
    download: used,
    total: remaining == null ? null : used + remaining,
  );
}

const Set<String> _proxyProtocols = {
  'vless',
  'vmess',
  'trojan',
  'shadowsocks',
  'hysteria',
};

/// The same server twice keeps its first place.
List<SubscribedServer> _distinct(List<SubscribedServer> servers) {
  final seen = <String>{};
  return [
    for (final server in servers)
      if (seen.add(server.identity)) server,
  ];
}

String _identity(Server server) => sha256Hex(
  utf8.encode(jsonEncode(encodeServer(server)[ConfigKeys.containers])),
);

const ConfigFailure _malformed = ConfigFailure(ConfigFailureReason.malformed);

ConfigFailure _why(AppFailure failure) => switch (failure) {
  final ConfigFailure config => config,
  _ => _malformed,
};

/// The fragment of a link, or its scheme: never the credentials in it.
String _nameOf(String line) {
  final hash = line.lastIndexOf('#');
  if (hash >= 0 && hash < line.length - 1) {
    return _fragment(line.substring(hash + 1));
  }
  final scheme = line.indexOf('://');
  return scheme > 0 ? line.substring(0, scheme) : 'line';
}

String _fragment(String value) {
  try {
    return Uri.decodeComponent(value);
  } on ArgumentError {
    return value;
  }
}

/// `#profile-title: ...` and the like, before the first server.
Map<String, String> _metaOf(List<String> lines) => {
  for (final line in lines)
    if (line.startsWith('#') && line.contains(':'))
      line.substring(1, line.indexOf(':')).trim().toLowerCase(): line
          .substring(line.indexOf(':') + 1)
          .trim(),
};

/// Plain or `base64:`. A title may also be bare base64.
String? _text(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  final trimmed = value.trim();
  if (trimmed.startsWith('base64:')) {
    return base64Text(trimmed.substring('base64:'.length));
  }
  return trimmed;
}

String? _announce(String? value) {
  final text = _text(value);
  if (text == null || text == '0') return null;
  return _capped(text);
}

/// A provider's text on a card: one banner, not a page.
String _capped(String text) =>
    text.length > 200 ? text.substring(0, 200) : text;

/// Why [parsed] gave no server: in the provider's words when it said any.
/// [sentDeviceId] decides a device refusal that names no reason.
SubscriptionFailure emptySubscription(
  ParsedSubscription parsed, {
  bool sentDeviceId = false,
}) {
  final meta = parsed.meta;
  if (meta.deviceRefusal case final refusal?) {
    final limit = switch (refusal) {
      DeviceRefusal.limitReached => true,
      DeviceRefusal.idMissing => false,
      DeviceRefusal.unnamed => sentDeviceId,
    };
    return SubscriptionFailure(
      limit
          ? SubscriptionFailureReason.deviceLimit
          : SubscriptionFailureReason.deviceIdRequired,
      said: meta.announce ?? meta.notice,
    );
  }
  final refusal = meta.refusal;
  if (refusal == null) {
    return meta.notice == null
        ? const SubscriptionFailure(SubscriptionFailureReason.empty)
        : SubscriptionFailure(
            SubscriptionFailureReason.provider,
            said: meta.notice,
          );
  }
  final said = [
    for (final part in [refusal.message, refusal.details])
      if (part?.trim() case final text? when text.isNotEmpty) _capped(text),
  ].join('\n');
  return SubscriptionFailure(
    SubscriptionFailureReason.provider,
    said: said.isEmpty ? null : said,
  );
}

/// Only `https`: a button here opens whatever it names.
String? _link(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || httpsUrl(trimmed) == null) return null;
  return trimmed;
}

/// What `subscription-userinfo` says, null without one. A 304 may carry it.
/// `upload=...; download=...; total=...; expire=...`, where panels also write
/// `1024.0`. Remnawave names the next reset in a header of its own.
SubscriptionUsage? usageOfHeaders(Map<String, String> headers) {
  final value = headers['subscription-userinfo'];
  if (value == null || value.trim().isEmpty) return null;
  final fields = <String, int>{
    for (final part in value.split(';'))
      if (part.split('=') case [final key, final number])
        if (num.tryParse(number.trim()) case final num parsed
            when parsed.isFinite && parsed >= 0)
          key.trim().toLowerCase(): parsed.truncate(),
  };
  if (fields.isEmpty) return null;
  return SubscriptionUsage(
    upload: fields['upload'],
    download: fields['download'],
    total: fields['total'],
    expire: _instant(fields['expire']),
    refill: _instant(
      int.tryParse(headers['subscription-refill-date']?.trim() ?? ''),
    ),
  );
}

/// Seconds or, past the year 3000, milliseconds. Null for what no date holds.
DateTime? _instant(int? value) {
  final milliseconds = switch (value) {
    final int seconds when seconds > 0 && seconds <= 32000000000 =>
      seconds * 1000,
    final int value when value > 32000000000 => value,
    _ => null,
  };
  return milliseconds == null || milliseconds > _lastMillisecond
      ? null
      : DateTime.fromMillisecondsSinceEpoch(milliseconds);
}

/// The latest instant [DateTime] can hold.
const int _lastMillisecond = 8640000000000000;
