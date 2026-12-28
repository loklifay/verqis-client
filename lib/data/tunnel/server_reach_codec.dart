import '../../domain/connection/failure_layers.dart';
import '../config/json_read.dart';

/// Past the steps' own timeouts: the doors are asked at once, then come up to
/// three greetings. The platform's own answer comes first.
Duration serverReachTime(Duration timeout, {required bool greets}) =>
    timeout * (greets ? 4 : 1) + const Duration(seconds: 10);

/// The answer of the desktop service's `server.reach` and of the Android probe
/// process, which share one shape. A door it left out or worded unknown is
/// [ServerDoor.silent].
ServerReach serverReachOf(Map<String, Object?> answer, int doors) {
  final opened = readStringList(answer, 'doors');
  final greeting = readObject(answer, 'greeting');
  GreetingAnswer? heard(String key) =>
      GreetingAnswer.values.asNameMap()[readString(greeting, key)];
  final own = heard('own');
  return ServerReach(
    doors: [
      for (var index = 0; index < doors; index++)
        (index < opened.length
                ? ServerDoor.values.asNameMap()[opened[index]]
                : null) ??
            ServerDoor.silent,
    ],
    greeting: own == null
        ? null
        : ServerGreeting(
            own: own,
            other: heard('other'),
            keyless: heard('keyless'),
          ),
  );
}
