/// How the connect button draws its state. Every state keeps a shape of its
/// own in each skin, so none is told by colour alone.
enum ConnectButtonSkin {
  /// A ring that thickens and glows once connected.
  ring,

  /// A plate the accent fills from the middle.
  disc,

  /// An open arc that closes.
  arc,

  /// The marks of a dial, short at rest and long once connected.
  ticks,

  /// The ring as a rounded square on a plate.
  tile,
}
