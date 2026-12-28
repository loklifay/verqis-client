/// Sending every datagram down a second link of the device too. The later copy
/// fails the far end's replay filter silently, so bandwidth does not add.
/// Android only: on Windows the engine's socket is not this project's.
enum DualPathMode {
  off,

  /// Only while the first link fails and briefly after it recovers, sparing the
  /// radio and the bill.
  handover,

  always;

  /// The native contract, in the config and the statistics. The ordinal is never
  /// read.
  String get wire => name;

  static DualPathMode of(String? wire) => DualPathMode.values.firstWhere(
    (mode) => mode.name == wire,
    orElse: () => off,
  );
}
