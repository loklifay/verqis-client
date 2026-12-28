/// Lowercased with `ё` read as `е`, as most Russian text is typed without it.
String foldForSearch(String text) => text.toLowerCase().replaceAll('ё', 'е');

/// The folded words of [query], none empty.
List<String> searchWords(String query) => [
  for (final word in foldForSearch(query).split(RegExp(r'\s+')))
    if (word.isNotEmpty) word,
];

/// Whether every one of [words] is somewhere in [text].
bool holdsWords(String text, List<String> words) {
  final folded = foldForSearch(text);
  return words.every(folded.contains);
}
