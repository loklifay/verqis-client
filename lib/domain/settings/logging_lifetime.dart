/// A log switched on for one problem and forgotten would record forever, so it
/// gets an end.
enum LoggingLifetime {
  hour(Duration(hours: 1)),
  day(Duration(days: 1)),
  week(Duration(days: 7)),
  twoWeeks(Duration(days: 14)),
  month(Duration(days: 30)),
  unlimited(null);

  const LoggingLifetime(this.duration);

  final Duration? duration;

  static const LoggingLifetime standard = twoWeeks;
}

/// Null for a log unstamped or kept with no end.
DateTime? loggingEnd(DateTime? since, LoggingLifetime lifetime) =>
    switch (lifetime.duration) {
      final duration? => since?.add(duration),
      null => null,
    };
