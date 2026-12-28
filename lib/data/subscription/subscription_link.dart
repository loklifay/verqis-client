import '../../core/https_url.dart';
import '../../core/text/base64_text.dart';
import '../tunnel/server_resolvers.dart';
import 'incy_link.dart';

typedef SubscriptionAddress = ({String address, String? name});

/// Apps whose «open in» link carries the address in its path, after one step.
const Map<String, String> _pathSteps = {
  'happ': 'add',
  'v2raytun': 'import',
  'streisand': 'import',
  'hiddify': 'import',
};

/// Apps whose link carries it as `url=`, the name as `name=` or a fragment.
const Set<String> _queryApps = {
  'clash',
  'clashx',
  'flclash',
  'hiddify',
  'karing',
  'v2box',
  'v2rayng',
  'sn',
  'sing-box',
  'foxray',
};

const String _resolversParameter = 'outbound-dns';

/// The resolvers another client's link names for the servers' names, as
/// Karing's `outbound-dns=` does: comma-separated, each kept only as a literal.
List<String> subscriptionResolversOf(String text) {
  final question = text.indexOf('?');
  if (question < 0) return const [];
  for (final pair in text.substring(question + 1).split('&')) {
    if (!pair.startsWith('$_resolversParameter=')) continue;
    return [
      for (final item in _decoded(
        pair.substring(_resolversParameter.length + 1),
      ).split(','))
        ?encryptedResolverUrl(item),
    ];
  }
  return const [];
}

/// What to subscribe to, from a plain `https` address or another client's link:
/// `happ://add/...`, `clash://install-config?url=...`, `sub://...`,
/// `incy://...`, an Outline `ssconf://...`. Null when none names a subscription.
Future<SubscriptionAddress?> readSubscriptionAddress(String text) async {
  final trimmed = text.trim();
  if (isIncyLink(trimmed)) {
    return switch (await readIncyLink(trimmed)) {
      IncySubscription(:final address, :final name) => (
        address: address,
        name: name,
      ),
      _ => null,
    };
  }
  if (httpsUrl(trimmed) != null) return (address: trimmed, name: null);
  return unwrapSubscriptionLink(trimmed);
}

/// The templates are those the panels hand out (Marzban's URL scheme guide).
/// The address may come raw, percent-encoded or, after `sub://`, in base64.
SubscriptionAddress? unwrapSubscriptionLink(String text) {
  final trimmed = text.trim();
  final separator = trimmed.indexOf('://');
  if (separator <= 0) return null;
  final scheme = trimmed.substring(0, separator).toLowerCase();
  final rest = trimmed.substring(separator + 3);

  if (_pathSteps[scheme] case final step?) {
    final prefix = '$step/';
    if (rest.toLowerCase().startsWith(prefix)) {
      final found = _address(rest.substring(prefix.length));
      if (found != null) return found;
    }
  }
  if (scheme == 'ssconf') return _address('https://$rest');
  if (scheme == 'sub') {
    final (body, name) = _withoutName(rest);
    final address = httpsUrl(body) != null ? body : base64Text(body)?.trim();
    if (address != null && httpsUrl(address) != null) {
      return (address: address, name: name);
    }
    return null;
  }
  if (_queryApps.contains(scheme)) return _fromQuery(rest);
  return null;
}

/// After `url=`, taken to the next `&name=` rather than the next `&`: an
/// address left unescaped keeps its own query.
SubscriptionAddress? _fromQuery(String rest) {
  final question = rest.indexOf('?');
  if (question < 0) return null;
  // Cut first, or an escaped address would run on into it up to `&name=`.
  final query = rest
      .substring(question + 1)
      .split('&')
      .where((pair) => !pair.startsWith('$_resolversParameter='))
      .join('&');
  final start = query.startsWith('url=') ? 0 : query.indexOf('&url=') + 1;
  if (!query.startsWith('url=', start)) return null;
  var value = query.substring(start + 'url='.length);
  String? name;
  final named = value.indexOf('&name=');
  if (named >= 0) {
    name = _decoded(_withoutName(value.substring(named + '&name='.length)).$1);
    value = value.substring(0, named);
  }
  final found = _address(value);
  if (found == null) return null;
  return (address: found.address, name: name ?? found.name);
}

/// [value] is the address with perhaps `#name` after it, escaped or not.
SubscriptionAddress? _address(String value) {
  var candidate = value;
  if (!candidate.contains('://')) candidate = _decoded(candidate);
  final (address, name) = _withoutName(candidate);
  if (httpsUrl(address) == null) return null;
  return (address: address, name: name);
}

(String, String?) _withoutName(String value) {
  final hash = value.lastIndexOf('#');
  if (hash < 0) return (value, null);
  final name = _decoded(value.substring(hash + 1)).trim();
  return (value.substring(0, hash), name.isEmpty ? null : name);
}

String _decoded(String value) {
  try {
    return Uri.decodeComponent(value);
  } on ArgumentError {
    return value;
  }
}
