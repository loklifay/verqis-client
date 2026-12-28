import '../../core/text/keyboard_layout.dart';
import '../../core/text/search_fold.dart';
import '../../data/geo/country_aliases.dart';
import '../../data/geo/country_names.dart';
import '../../domain/server/server.dart';

/// Where [byCity], a city also stands for its country.
typedef SearchReading = ({List<String> words, bool byCity});

/// [query] as typed, then as typed on the other keyboard layouts. By city
/// last: a server named after it goes before the rest of its country.
Iterable<SearchReading> searchReadings(String query) sync* {
  final typed = query.trim();
  if (typed.isEmpty) return;
  final readings = [
    for (final reading in [typed, ...otherLayoutReadings(typed)])
      searchWords(reading),
  ];
  for (final byCity in [false, true]) {
    for (final words in readings) {
      yield (words: words, byCity: byCity);
    }
  }
}

/// Every word of [reading] is in the name shown or the country of the flag in
/// either language. The address takes a single word only, or a digit would
/// find nearly every address.
bool serverMatches(
  Server server,
  SearchReading reading,
  CountryNames names, {
  required String title,
}) {
  final (:words, :byCity) = reading;
  if (words case [final word]
      when foldForSearch(server.hostName).contains(word)) {
    return true;
  }
  final text = foldForSearch(title);
  final country = server.country;
  return words.every(
    (word) =>
        text.contains(word) ||
        (country != null &&
            (names.matches(country, word) ||
                (byCity && isCityOf(country, word)))),
  );
}

/// [members] that the first reading of [query] finding any of them finds.
List<Server> findServers(
  List<Server> members,
  String query,
  CountryNames names, {
  required String Function(Server server) titleOf,
}) {
  if (query.trim().isEmpty) return members;
  for (final reading in searchReadings(query)) {
    final found = [
      for (final server in members)
        if (serverMatches(server, reading, names, title: titleOf(server)))
          server,
    ];
    if (found.isNotEmpty) return found;
  }
  return const [];
}
