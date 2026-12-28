import 'package:verqis_client/domain/connection/failure_layers.dart';
import 'package:flutter_test/flutter_test.dart';

FailureLayers _over(
  EntranceOpening opening, {
  bool machineKnown = true,
  ServerNameAnswer? name,
  ServerDoor? door = ServerDoor.open,
  ServerGreeting? greeting,
  ThroughAnswer? through = ThroughAnswer.silent,
  ServerDoor? machine,
}) => FailureLayers(
  opening: opening,
  port: 443,
  machineKnown: machineKnown,
  name: name,
  door: door,
  greeting: greeting,
  through: through,
  machine: machine,
  complete: true,
);

FailureCause? _greeted(
  EntranceOpening opening,
  GreetingAnswer own, [
  GreetingAnswer? other,
]) => _over(
  opening,
  greeting: ServerGreeting(own: own, other: other),
).cause;

void main() {
  test('nothing is concluded before the look is over', () {
    const layers = FailureLayers(
      opening: EntranceOpening.reality,
      name: ServerNameAnswer.missing,
    );

    expect(layers.cause, isNull);
  });

  test('a name that leads nowhere is the cause whatever else is known', () {
    expect(
      _over(EntranceOpening.reality, name: ServerNameAnswer.missing).cause,
      FailureCause.nameMissing,
    );
    expect(
      _over(EntranceOpening.silent, name: ServerNameAnswer.misled).cause,
      FailureCause.nameMisled,
    );
  });

  test('a request that came back leaves nothing to explain', () {
    expect(
      _over(
        EntranceOpening.reality,
        through: ThroughAnswer.answered,
        greeting: const ServerGreeting(own: GreetingAnswer.cut),
      ).cause,
      FailureCause.none,
    );
    expect(
      _over(EntranceOpening.tls, through: ThroughAnswer.frozen).cause,
      FailureCause.frozen,
    );
  });

  test('a door is told apart from the machine behind it', () {
    FailureCause? shut(ServerDoor door, ServerDoor? machine) =>
        _over(EntranceOpening.reality, door: door, machine: machine).cause;

    expect(shut(ServerDoor.refused, null), FailureCause.portClosed);
    expect(shut(ServerDoor.silent, ServerDoor.open), FailureCause.portBlocked);
    expect(
      shut(ServerDoor.silent, ServerDoor.refused),
      FailureCause.portBlocked,
    );
    expect(
      shut(ServerDoor.silent, ServerDoor.silent),
      FailureCause.serverSilent,
    );
  });

  test('another name answered on the same port means the name is cut', () {
    for (final own in [
      GreetingAnswer.cut,
      GreetingAnswer.silent,
      GreetingAnswer.broken,
    ]) {
      expect(
        _greeted(EntranceOpening.reality, own, GreetingAnswer.stranger),
        FailureCause.siteNameCut,
      );
      expect(
        _greeted(EntranceOpening.reality, own, GreetingAnswer.silent),
        FailureCause.handshakeCut,
      );
    }
  });

  test('the name answered with no key means the site does not fit', () {
    expect(
      _over(
        EntranceOpening.reality,
        greeting: const ServerGreeting(
          own: GreetingAnswer.cut,
          other: GreetingAnswer.stranger,
          keyless: GreetingAnswer.stranger,
        ),
      ).cause,
      FailureCause.siteUnfit,
    );
  });

  test('the site in the place of the server means the key, under REALITY', () {
    expect(
      _greeted(EntranceOpening.reality, GreetingAnswer.stranger),
      FailureCause.keyRefused,
    );
    expect(
      _greeted(EntranceOpening.tls, GreetingAnswer.stranger),
      FailureCause.foreignServer,
    );
  });

  test('a server reached that lets nothing through is not the network', () {
    expect(
      _greeted(EntranceOpening.reality, GreetingAnswer.accepted),
      FailureCause.nothingThrough,
    );
    expect(_over(EntranceOpening.plain).cause, FailureCause.nothingThrough);
  });

  test('an entrance over UDP is told only against the rest of the machine', () {
    FailureCause? beside(ServerDoor? machine, {bool known = true}) => _over(
      EntranceOpening.silent,
      door: null,
      machine: machine,
      machineKnown: known,
    ).cause;

    expect(beside(ServerDoor.open), FailureCause.entranceSilent);
    expect(
      beside(ServerDoor.refused, known: false),
      FailureCause.entranceSilent,
    );
    expect(beside(ServerDoor.silent), FailureCause.serverSilent);
    expect(
      beside(ServerDoor.silent, known: false),
      FailureCause.undetermined,
      reason: 'a port nobody promised proves nothing by keeping silent',
    );
    expect(beside(null), FailureCause.undetermined);
  });

  test('a platform that could not look names no cause', () {
    expect(
      _over(EntranceOpening.reality, door: null).cause,
      FailureCause.unasked,
    );
    expect(_over(EntranceOpening.reality).cause, FailureCause.unasked);
  });
}
