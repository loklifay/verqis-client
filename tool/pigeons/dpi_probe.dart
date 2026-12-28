import 'package:pigeon/pigeon.dart';

/// Android alone: the search runs the engine the bypass is written by.
@HostApi()
abstract class DpiProbeHostApi {
  /// The handle of the network a search measures, held for the whole of it:
  /// the one under any tunnel now. Null where there is none.
  int? pinNetwork();

  /// Starts a search on [network], what [pinNetwork] answered, that ends
  /// [budgetMillis] from now. The answer is the run every later call names.
  @async
  int begin(int network, int budgetMillis);

  /// [candidates] and the answer are the JSON documents of the engine, which
  /// writes and reads them itself. [firstOnly] asks the name's first address
  /// alone. The call answers what it measured within [budgetMillis].
  @async
  String probe(
    int run,
    String name,
    String candidates,
    int timeoutMillis,
    bool firstOnly,
    int budgetMillis,
  );

  /// One QUIC Initial for [name]. The answer is the engine's JSON as well.
  @async
  String probeQuic(int run, String name, int timeoutMillis);

  /// Every Telegram datacenter through the relay's [endpoints], a JSON
  /// object, on [network]. The answer is the engine's JSON.
  @async
  String checkTelegram(int network, String endpoints);

  /// Stops [run]: a call of it in flight answers at once with what it
  /// measured.
  void end(int run);
}
