/// A feature whose price is asked about once, the first time it is turned on.
enum ExperimentalFeature {
  dualPathAlways,
  dpiFakeStream,

  /// Not experimental but unofficial: the price is the account.
  amneziaPremium;

  /// The ordinal would move with a new value.
  String get wire => name;

  static ExperimentalFeature? of(String wire) {
    for (final feature in values) {
      if (feature.wire == wire) return feature;
    }
    return null;
  }
}
