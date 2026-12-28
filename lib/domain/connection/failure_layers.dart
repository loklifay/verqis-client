import 'package:meta/meta.dart';

/// What a TCP connection to a port of the server came to.
enum ServerDoor {
  open,

  /// The machine is there with nothing listening.
  refused,

  silent;

  /// Whether anything at the address answered.
  bool get isThere => this != silent;
}

/// What came back to a TLS greeting.
enum GreetingAnswer {
  /// The server itself.
  accepted,

  /// A certificate that is not the server's. REALITY hands a greeting whose key
  /// it does not take over to the site it hides behind.
  stranger,

  /// A TLS alert.
  refused,

  /// Something, and then nothing before the handshake was over.
  broken,

  cut,

  silent;

  bool get isHeard => this != cut && this != silent;
}

@immutable
final class ServerGreeting {
  const ServerGreeting({required this.own, this.other, this.keyless});

  /// Under the entrance's own name, with its key.
  final GreetingAnswer own;

  /// Under a name no filter looks for, asked when nothing whole came back to
  /// [own].
  final GreetingAnswer? other;

  /// Under REALITY's own name with no key, asked once [other] was heard.
  final GreetingAnswer? keyless;

  @override
  bool operator ==(Object other) =>
      other is ServerGreeting &&
      other.own == own &&
      other.other == this.other &&
      other.keyless == keyless;

  @override
  int get hashCode => Object.hash(own, other, keyless);
}

/// One look at a server from the device.
@immutable
final class ServerReach {
  const ServerReach({this.doors = const <ServerDoor>[], this.greeting});

  /// In the order they were asked in.
  final List<ServerDoor> doors;

  /// Null for an entrance not greeted, or one with no TLS over TCP.
  final ServerGreeting? greeting;
}

enum ServerNameAnswer {
  found,
  missing,

  /// An address no server on the internet has, put there by the network.
  misled,
}

/// What a request sent the way the session goes came to.
enum ThroughAnswer {
  answered,
  silent,

  /// Stalled past the first kilobytes.
  frozen,

  /// The platform could not ask.
  unasked,
}

/// How an entrance opens, which decides what can be told of it from outside.
enum EntranceOpening {
  /// Over TCP with REALITY.
  reality,

  /// Over TCP with a certificate of its own.
  tls,

  /// Over TCP with nothing to greet.
  plain,

  /// Over UDP or a storage, which keep silent alike whatever went wrong.
  silent;

  bool get greets => this == reality || this == tls;
}

/// Where a connection to the server breaks off, deepest layer last.
enum FailureCause {
  /// Nothing breaks now.
  none,
  nameMissing,
  nameMisled,

  /// No port of the machine answers.
  serverSilent,

  portClosed,

  /// The machine answers elsewhere.
  portBlocked,

  /// The same port answers another name.
  siteNameCut,

  /// The name is answered and a greeting with the key is hung up on: the site no
  /// longer fits the server.
  siteUnfit,

  /// The port opens and no name is answered.
  handshakeCut,

  /// The site behind REALITY answered in the server's place.
  keyRefused,

  /// The certificate is another server's.
  foreignServer,

  /// The server is reached and lets nothing through.
  nothingThrough,

  frozen,

  /// The machine answers and an entrance that says nothing of itself does not.
  entranceSilent,

  /// Such an entrance on a machine no other port of which is known.
  undetermined,

  /// The platform could not look.
  unasked,
}

/// What was found of each layer, null while it is not known.
@immutable
final class FailureLayers {
  const FailureLayers({
    required this.opening,
    this.port,
    this.named = false,
    this.machineKnown = false,
    this.asksHandshake = false,
    this.name,
    this.door,
    this.greeting,
    this.through,
    this.machine,
    this.complete = false,
  });

  final EntranceOpening opening;

  /// The entrance's own. Null where it has none, as one through a storage.
  final int? port;

  /// Whether the server is dialled by a name.
  final bool named;

  /// Whether [machine] was asked at a port that is meant to be open.
  final bool machineKnown;

  /// Whether [through] is a handshake alone, as a WireGuard entrance is asked.
  final bool asksHandshake;

  final ServerNameAnswer? name;
  final ServerDoor? door;
  final ServerGreeting? greeting;
  final ThroughAnswer? through;

  /// The best answer of the machine's other ports.
  final ServerDoor? machine;

  final bool complete;

  FailureLayers copyWith({
    ServerNameAnswer? name,
    ServerDoor? door,
    ServerGreeting? greeting,
    ThroughAnswer? through,
    ServerDoor? machine,
    bool? complete,
  }) => FailureLayers(
    opening: opening,
    port: port,
    named: named,
    machineKnown: machineKnown,
    asksHandshake: asksHandshake,
    name: name ?? this.name,
    door: door ?? this.door,
    greeting: greeting ?? this.greeting,
    through: through ?? this.through,
    machine: machine ?? this.machine,
    complete: complete ?? this.complete,
  );

  /// Null until [complete].
  FailureCause? get cause => complete ? _cause : null;

  FailureCause get _cause {
    switch (name) {
      case ServerNameAnswer.missing:
        return FailureCause.nameMissing;
      case ServerNameAnswer.misled:
        return FailureCause.nameMisled;
      case ServerNameAnswer.found || null:
    }
    switch (through) {
      case ThroughAnswer.answered:
        return FailureCause.none;
      case ThroughAnswer.frozen:
        return FailureCause.frozen;
      case ThroughAnswer.silent || ThroughAnswer.unasked || null:
    }
    return opening == EntranceOpening.silent ? _ofSilent : _ofDoor;
  }

  FailureCause get _ofSilent => switch (machine) {
    ServerDoor.open || ServerDoor.refused => FailureCause.entranceSilent,
    ServerDoor.silent when machineKnown => FailureCause.serverSilent,
    ServerDoor.silent || null => FailureCause.undetermined,
  };

  FailureCause get _ofDoor => switch (door) {
    null => FailureCause.unasked,
    ServerDoor.refused => FailureCause.portClosed,
    ServerDoor.silent =>
      machine?.isThere ?? false
          ? FailureCause.portBlocked
          : FailureCause.serverSilent,
    ServerDoor.open when opening.greets => _ofGreeting,
    ServerDoor.open => FailureCause.nothingThrough,
  };

  FailureCause get _ofGreeting => switch (greeting) {
    null => FailureCause.unasked,
    ServerGreeting(own: GreetingAnswer.accepted) => FailureCause.nothingThrough,
    ServerGreeting(own: GreetingAnswer.stranger || GreetingAnswer.refused) =>
      opening == EntranceOpening.reality
          ? FailureCause.keyRefused
          : FailureCause.foreignServer,
    ServerGreeting(:final other?, :final keyless) when other.isHeard =>
      keyless?.isHeard ?? false
          ? FailureCause.siteUnfit
          : FailureCause.siteNameCut,
    ServerGreeting() => FailureCause.handshakeCut,
  };

  /// For a snapshot, in English and with no name or address in it. A layer not
  /// asked is a dash.
  Map<String, String> get facts => {
    'Entrance': opening.name,
    if (named) 'Name': name?.name ?? '-',
    if (opening != EntranceOpening.silent) 'Port': door?.name ?? '-',
    if (opening.greets) ...{
      'Greeting': greeting?.own.name ?? '-',
      'Another name': greeting?.other?.name ?? '-',
      'With no key': greeting?.keyless?.name ?? '-',
    },
    'Through': through?.name ?? '-',
    'Other ports':
        '${machine?.name ?? '-'}${machineKnown ? '' : ', a guessed one'}',
    'Cause': cause?.name ?? '-',
  };
}
