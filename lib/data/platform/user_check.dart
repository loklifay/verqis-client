/// What came of asking the system who is at the device.
enum UserCheck {
  confirmed,

  /// Cancelled, or not recognised.
  refused,

  /// The device has no screen lock to ask with any more.
  unavailable,
}
