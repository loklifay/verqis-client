/// `listEquals` without Flutter, for the console binary.
bool listsEqual<T>(List<T>? left, List<T>? right) {
  if (identical(left, right)) return true;
  if (left == null || right == null) return false;
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index += 1) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

/// [mine] first, then each of [theirs] under a key none of [mine] has, in its
/// order. [theirs] is not checked against itself.
List<T> mergedByKey<T, K>(
  Iterable<T> mine,
  Iterable<T> theirs,
  K Function(T) keyOf,
) {
  final known = {for (final item in mine) keyOf(item)};
  return [
    ...mine,
    for (final item in theirs)
      if (!known.contains(keyOf(item))) item,
  ];
}
