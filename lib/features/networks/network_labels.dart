import 'package:flutter/widgets.dart';

import '../../domain/network/trusted_network.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';

IconData transportIcon(NetworkTransport transport) => switch (transport) {
  NetworkTransport.wifi => AppIcons.transportWifi,
  NetworkTransport.ethernet => AppIcons.transportWired,
  NetworkTransport.cellular => AppIcons.transportMobile,
  NetworkTransport.other => AppIcons.transportOther,
};

String transportLabel(AppLocalizations l10n, NetworkTransport transport) =>
    switch (transport) {
      NetworkTransport.wifi => l10n.networkTransportWifi,
      NetworkTransport.ethernet => l10n.networkTransportWired,
      NetworkTransport.cellular => l10n.networkTransportMobile,
      NetworkTransport.other => l10n.networkTransportOther,
    };

/// Two homes behind the same router model are one entry, so this names the
/// subnet and router that matched rather than a place.
String fingerprintDetails(
  AppLocalizations l10n,
  NetworkFingerprint fingerprint,
) {
  if (fingerprint.transport == NetworkTransport.cellular) {
    return l10n.trustedNetworksMobile;
  }
  return [
    if (fingerprint.subnet case final String subnet) subnet,
    if (fingerprint.gateway case final String gateway) gateway,
  ].join(' · ');
}
