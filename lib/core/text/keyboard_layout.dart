/// The keys of each layout in the order of the US one, unshifted. A text
/// typed on the wrong one maps back key by key.
const String _us = "`qwertyuiop[]asdfghjkl;'zxcvbnm,./";

const List<String> _layouts = <String>[
  // Russian ЙЦУКЕН.
  'ёйцукенгшщзхъфывапролджэячсмитьбю.',
  // Ukrainian ЙЦУКЕН.
  "'йцукенгшщзхїфівапролджєячсмитьбю.",
];

/// What [text] reads as when typed on another layout, nearest first, without
/// [text] itself.
List<String> otherLayoutReadings(String text) {
  final lower = text.toLowerCase();
  final readings = <String>{};
  for (final layout in _layouts) {
    readings
      ..add(_retype(lower, from: _us, to: layout))
      ..add(_retype(lower, from: layout, to: _us));
  }
  return [
    for (final reading in readings)
      if (reading != lower) reading,
  ];
}

String _retype(String text, {required String from, required String to}) {
  final keys = from.runes.toList();
  final mapped = to.runes.toList();
  return String.fromCharCodes([
    for (final rune in text.runes)
      switch (keys.indexOf(rune)) {
        -1 => rune,
        final index => mapped[index],
      },
  ]);
}
