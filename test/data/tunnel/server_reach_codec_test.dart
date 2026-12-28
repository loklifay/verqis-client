import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/tunnel/server_reach_codec.dart';
import 'package:verqis_client/domain/connection/failure_layers.dart';

void main() {
  test('doors keep their order and a greeting both its names', () {
    final reach = serverReachOf({
      'doors': ['open', 'refused'],
      'greeting': {'own': 'cut', 'other': 'stranger', 'keyless': 'silent'},
    }, 2);

    expect(reach.doors, [ServerDoor.open, ServerDoor.refused]);
    expect(
      reach.greeting,
      const ServerGreeting(
        own: GreetingAnswer.cut,
        other: GreetingAnswer.stranger,
        keyless: GreetingAnswer.silent,
      ),
    );
  });

  test('a door left out or worded unknown is silent', () {
    final reach = serverReachOf({
      'doors': ['ajar'],
    }, 2);

    expect(reach.doors, [ServerDoor.silent, ServerDoor.silent]);
    expect(reach.greeting, isNull);
  });

  test('a greeting is given three more steps than the doors', () {
    const step = Duration(seconds: 5);

    expect(
      serverReachTime(step, greets: true) -
          serverReachTime(step, greets: false),
      step * 3,
    );
  });
}
