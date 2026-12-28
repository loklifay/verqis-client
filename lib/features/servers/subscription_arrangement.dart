import '../../data/geo/country_names.dart';
import '../../data/tunnel/probe_result.dart';
import '../../domain/server/server.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/subscription_view.dart';
import 'server_shelves.dart';

final RegExp _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// [name] as [emoji] shows it. A name that is nothing but emoji stays whole.
String shownName(String name, NameEmoji emoji) {
  final trimmed = name.trimLeft();
  final shown = switch (emoji) {
    NameEmoji.keep => name,
    NameEmoji.flag =>
      flagOfName(trimmed) == null
          ? name
          : String.fromCharCodes(trimmed.runes.skip(2)).trimLeft(),
    NameEmoji.all => switch (trimmed.indexOf(_letterOrDigit)) {
      < 0 => name,
      final start => trimmed.substring(start),
    },
  };
  return shown.isEmpty ? name : shown;
}

/// What arranging asks of each server.
typedef ServerFacts = ({
  ProbeResult? ping,
  String protocol,
  String? country,
  ServerPlace place,
});

/// One server while its list is ordered by [emoji]'s way of showing names.
final class _Arranged {
  _Arranged(this.index, this.server, this.facts, this.emoji);

  final int index;
  final Server server;
  final ServerFacts facts;
  final NameEmoji emoji;

  late final String name = shownName(server.name, emoji).toLowerCase();
}

/// [members] filtered and ordered by [view]. A sort keeps the provider's order
/// among equals. [names] orders the regions.
List<Server> arrangeSubscription(
  List<Server> members,
  SubscriptionView view,
  ServerFacts Function(Server server) factsOf, {
  required CountryNames names,
}) {
  bool shown(ServerFacts facts) {
    final (:ping, :protocol, :country, place: _) = facts;
    if (view.hideSilent && (ping is ProbeSilence || ping is ProbeUnaskable)) {
      return false;
    }
    if (ping case ProbeAnswered(:final perExchange)) {
      final millis = perExchange.inMilliseconds;
      if (millis < (view.pingFrom ?? millis)) return false;
      if (millis > (view.pingTo ?? millis)) return false;
    }
    if (view.protocols.isNotEmpty && !view.protocols.contains(protocol)) {
      return false;
    }
    if (view.countries.isNotEmpty && !view.countries.contains(country)) {
      return false;
    }
    return true;
  }

  final kept = [
    for (final (index, server) in members.indexed)
      if (factsOf(server) case final facts when shown(facts))
        _Arranged(index, server, facts, view.nameEmoji),
  ];
  int byPing(ServerFacts left, ServerFacts right) =>
      comparePings(left.ping, right.ping);
  int byCountry(ServerFacts left, ServerFacts right) {
    final (mine, theirs) = (left.country, right.country);
    if (mine == theirs) return byPing(left, right);
    if (mine == null) return 1;
    if (theirs == null) return -1;
    return mine.compareTo(theirs);
  }

  if (view.sort != SubscriptionSort.provider) {
    kept.sort((left, right) {
      final order = switch (view.sort) {
        SubscriptionSort.ping => byPing(left.facts, right.facts),
        SubscriptionSort.name => left.name.compareTo(right.name),
        SubscriptionSort.country => byCountry(left.facts, right.facts),
        SubscriptionSort.region => switch (compareRegions(
          left.facts.place,
          right.facts.place,
          names,
        )) {
          0 => left.name.compareTo(right.name),
          final order => order,
        },
        SubscriptionSort.provider => 0,
      };
      return order != 0 ? order : left.index.compareTo(right.index);
    });
  }
  return [for (final entry in kept) entry.server];
}

int comparePings(ProbeResult? left, ProbeResult? right) =>
    _pingRank(left).compareTo(_pingRank(right));

/// Answers first, fastest first, then what is not measured yet, then silence,
/// then what could not be asked.
int _pingRank(ProbeResult? ping) => switch (ping) {
  ProbeAnswered(:final perExchange) => perExchange.inMilliseconds,
  null => 1 << 30,
  ProbeSilence() => (1 << 30) + 1,
  ProbeUnaskable() => (1 << 30) + 2,
};
