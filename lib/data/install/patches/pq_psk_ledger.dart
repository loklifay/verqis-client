import 'package:meta/meta.dart';

import '../legacy_names.dart';

/// Which ephemeral key stands in for which installation key.
const String pqPskLedgerPath = '$verqisDirectory/pqpsk.ledger';

typedef PeerVolume = ({int received, int sent});

/// Live ephemeral keys with their owners, and what gone ones carried per owner.
@immutable
final class PqPskLedger {
  const PqPskLedger({this.owners = const {}, this.retired = const {}});

  final Map<String, String> owners;
  final Map<String, PeerVolume> retired;

  bool get isEmpty => owners.isEmpty && retired.isEmpty;

  static PqPskLedger parse(String text) {
    final owners = <String, String>{};
    final retired = <String, PeerVolume>{};
    for (final line in text.split('\n')) {
      switch (line.trim().split(RegExp(r'\s+'))) {
        case ['ephemeral', final ephemeral, final owner]:
          owners[ephemeral] = owner;
        case ['retired', final owner, final received, final sent]:
          if ((int.tryParse(received), int.tryParse(sent)) case (
            final int received,
            final int sent,
          )) {
            retired[owner] = (received: received, sent: sent);
          }
      }
    }
    return PqPskLedger(owners: owners, retired: retired);
  }

  /// Counts every ephemeral key, live or gone, under its owner.
  Map<String, PeerVolume> fold(Map<String, PeerVolume> transfer) {
    final folded = <String, PeerVolume>{};
    void add(String key, PeerVolume volume) {
      final before = folded[key] ?? (received: 0, sent: 0);
      folded[key] = (
        received: before.received + volume.received,
        sent: before.sent + volume.sent,
      );
    }

    for (final MapEntry(:key, :value) in transfer.entries) {
      add(owners[key] ?? key, value);
    }
    for (final MapEntry(:key, :value) in retired.entries) {
      add(key, value);
    }
    return folded;
  }

  Set<String> get folded => {...owners.values, ...retired.keys};
}

/// Reads `awg show <interface> transfer` or `show all transfer`.
Map<String, PeerVolume> parseTransfer(String output) {
  final transfer = <String, PeerVolume>{};
  for (final line in output.split('\n')) {
    final fields = line.trim().split(RegExp(r'\s+'));
    if (fields.length < 3) continue;
    final tail = fields.sublist(fields.length - 3);
    if ((int.tryParse(tail[1]), int.tryParse(tail[2])) case (
      final int received,
      final int sent,
    )) {
      transfer[tail[0]] = (received: received, sent: sent);
    }
  }
  return transfer;
}

/// The awk twin of [PqPskLedger.fold] for the access limits sweep. A fourth
/// column says whether ephemeral peers went into the line.
const String pqPskFoldProgram = r'''
FNR == NR {
  if ($1 == "ephemeral") { owner[$2] = $3; folded[$3] = 1 }
  else if ($1 == "retired") { received[$2] += $3; sent[$2] += $4; seen[$2] = 1; folded[$2] = 1 }
  next
}
{
  key = $1
  if (key in owner) key = owner[key]
  received[key] += $2; sent[key] += $3; seen[key] = 1
}
END { for (key in seen) printf "%s\t%.0f\t%.0f\t%d\n", key, received[key], sent[key], (key in folded) }
''';
