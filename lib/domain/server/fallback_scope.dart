/// How far the fallback chain may go from a server the person chose. Never
/// widened by itself: a scope whose group is gone holds the server alone.
enum FallbackScope {
  server,
  group,
  list;

  /// The chain stays among the ways in of the same provider or subscription,
  /// as a jump to another country unasked is worse than a failure.
  static const FallbackScope standard = group;

  static FallbackScope parse(String? stored) => values.firstWhere(
    (scope) => scope.name == stored,
    orElse: () => standard,
  );
}
