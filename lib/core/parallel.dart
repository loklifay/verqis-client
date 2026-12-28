import 'dart:async';

/// A failure arrives as itself, not wrapped in a [ParallelWaitError], which no
/// `on AppFailure` would catch.
Future<(A, B)> bothOf<A, B>(Future<A> first, Future<B> second) async {
  try {
    return await (first, second).wait;
  } on ParallelWaitError<(A?, B?), (AsyncError?, AsyncError?)> catch (error) {
    final failure = error.errors.$1 ?? error.errors.$2;
    if (failure == null) rethrow;
    Error.throwWithStackTrace(failure.error, failure.stackTrace);
  }
}
