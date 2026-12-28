import '../net/https_fetch.dart';

/// tg-ws-proxy's shared list of zones fronting `kwsN` (MIT, Flowseal). Kept in
/// its encoded form, as upstream publishes it, so a scraper of the source sees
/// no list of domains to block.
final Uri _telegramCommunityUrl = Uri.parse(
  'https://raw.githubusercontent.com/Flowseal/tg-ws-proxy/main'
  '/.github/cfproxy-domains.txt',
);

/// Upstream's list as of 01.11.2026, used until a fetch has succeeded.
const List<String> _bundled = <String>[
  'virkgj.com',
  'vmmzovy.com',
  'mkuosckvso.com',
  'zaewayzmplad.com',
  'twdmbzcm.com',
  'awzwsldi.com',
  'clngqrflngqin.com',
  'tjacxbqtj.com',
  'bxaxtxmrw.com',
  'dmohrsgmohcrwb.com',
  'vwbmtmoi.com',
  'khgrre.com',
  'ulihssf.com',
  'tmhqsdqmfpmk.com',
  'xwuwoqbm.com',
  'orgcnunpj.com',
  'zhkuldz.com',
  'zypoljnslxa.com',
  'efabnxaowuzs.com',
  'zaftuzsftqdq.com',
];

final List<String> bundledTelegramCommunity = [
  for (final encoded in _bundled) ?_communityDomain(encoded),
];

/// Upstream ignores an answer with fewer valid lines than this and keeps what
/// it had: a truncated or vandalised file must not empty the pool.
const int _minimumDomains = 3;

const int _maximumBytes = 64 * 1024;

/// The decoded domains of a fetched list, or null where it is not one.
List<String>? readTelegramCommunity(String body) {
  final domains = <String>[];
  for (final line in body.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final domain = _communityDomain(trimmed);
    if (domain != null && !domains.contains(domain)) domains.add(domain);
  }
  return domains.length < _minimumDomains ? null : domains;
}

/// Null where nothing usable arrived.
Future<List<String>?> fetchTelegramCommunity({HttpsProxy? via}) async {
  final answer = await fetchHttps(
    _telegramCommunityUrl,
    what: 'The Telegram community list',
    maxBytes: _maximumBytes,
    headers: const {'accept': 'text/plain'},
    via: via,
  );
  final body = answer.body;
  return body == null ? null : readTelegramCommunity(body);
}

/// Each letter of the label is shifted back by the number of letters in it,
/// and `.com` stands for `.co.uk`, a line without `.com` is taken as written.
String? _communityDomain(String encoded) {
  final lower = encoded.toLowerCase();
  final domain = lower.endsWith('.com')
      ? '${_shiftedBack(lower.substring(0, lower.length - 4))}.co.uk'
      : lower;
  return _isDomain(domain) ? domain : null;
}

String _shiftedBack(String label) {
  final shift = label.runes.where(_isLetter).length;
  return String.fromCharCodes([
    for (final rune in label.runes)
      _isLetter(rune) ? (rune - _a - shift) % 26 + _a : rune,
  ]);
}

const int _a = 0x61;

bool _isLetter(int rune) => rune >= _a && rune <= 0x7a;

final RegExp _label = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$');

bool _isDomain(String domain) {
  if (domain.length > 253) return false;
  final labels = domain.split('.');
  if (labels.length < 2 || !labels.every(_label.hasMatch)) return false;
  final top = labels.last;
  return top.length >= 2 && top.contains(RegExp('[a-z]'));
}
