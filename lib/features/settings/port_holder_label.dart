import '../../domain/settings/port_holder.dart';
import '../../l10n/app_localizations.dart';

String portTakenLabel(AppLocalizations l10n, int port, PortHolder? holder) =>
    switch (holder) {
      null => l10n.proxyPortTaken(port),
      PortHolder(name: '', :final pid) => l10n.proxyPortTakenByProcess(
        port,
        pid,
      ),
      PortHolder(:final name) => l10n.proxyPortTakenBy(port, name),
    };
