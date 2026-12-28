enum SettingsTilesSkin {
  /// The icon on a disc, the disc filled in the accent when on.
  disc,

  /// What is on is tinted in a pale accent.
  tone,

  /// What is on is the chosen row: a raised ground and an accent bar.
  chosen,

  /// The reading of a tile in large figures under a small caption.
  figures,

  /// No cards: icons on squares, as on a desktop.
  icons,

  /// The reading of a tile in a sunken well.
  wells,

  /// The tiles share one card, split by hairlines.
  panel;

  /// Its tiles have no ground of their own, which they take while edited.
  bool get groundless => this == icons || this == panel;
}
