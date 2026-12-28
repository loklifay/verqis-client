import '../../domain/traffic/rule_source.dart';
import '../net/https_fetch.dart';

/// Exactly one of the two is set.
typedef FetchedList = ({String? body, RuleSourceFailure? failure});

typedef RuleSourceFetch = Future<FetchedList> Function(Uri url);

/// Generous, as it runs unattended and may go through the tunnel.
Future<FetchedList> fetchRuleSourceWithin(
  Uri url, {
  Duration limit = const Duration(seconds: 30),
  HttpsProxy? via,
}) async {
  final answer = await fetchHttps(
    url,
    what: 'A rule source',
    maxBytes: ruleSourceMaxBytes,
    headers: const {'accept': 'text/plain, */*'},
    limit: limit,
    via: via,
  );
  return (
    body: answer.body,
    failure: switch (answer.failure) {
      null => null,
      HttpsFetchFailure.refused ||
      HttpsFetchFailure.unavailable ||
      // Never asked for: this fetch sends no tag.
      HttpsFetchFailure.unchanged => RuleSourceFailure.refused,
      HttpsFetchFailure.unreachable => RuleSourceFailure.unreachable,
      HttpsFetchFailure.tooLarge => RuleSourceFailure.tooLarge,
    },
  );
}
