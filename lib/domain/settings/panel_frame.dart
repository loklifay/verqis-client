/// How the navigation panel beside the screen stands: along the window's
/// edge, or as floating pieces (the mark, the tabs, settings and quitting)
/// placed one of three ways.
enum PanelFrame {
  attached,

  /// All pieces one under another at the top.
  top,

  /// The mark at the top, the tabs and the rest together halfway down.
  centre,

  /// The mark and the tabs at the top, settings and quitting at the bottom.
  apart;

  bool get floating => this != attached;
}
