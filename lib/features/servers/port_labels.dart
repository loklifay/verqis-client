import '../../domain/server/port_forwarding.dart';
import '../../l10n/app_localizations.dart';

String portListProblemText(
  PortListProblem problem,
  String detail,
  AppLocalizations l10n,
) => switch (problem) {
  PortListProblem.empty => l10n.portListErrorEmpty,
  PortListProblem.notANumber => l10n.portListErrorNotANumber(detail),
  PortListProblem.outOfRange => l10n.portListErrorOutOfRange(detail),
  PortListProblem.reversed => l10n.portListErrorReversed(detail),
  PortListProblem.overlapping => l10n.portListErrorOverlapping(detail),
};
