import 'package:flutter/widgets.dart';

import '../../domain/service/service_container.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';

String serviceName(ServiceContainer service, AppLocalizations l10n) =>
    switch (service) {
      ServiceContainer.sftp => l10n.serviceSftp,
      ServiceContainer.socks5Proxy => l10n.serviceSocks5,
      ServiceContainer.mtProxy => l10n.serviceMtProxy,
      ServiceContainer.telemt => l10n.serviceTelemt,
      ServiceContainer.tProxy => l10n.serviceTProxy,
      ServiceContainer.torWebsite => l10n.serviceTorWebsite,
      ServiceContainer.amneziaDns => l10n.serviceAmneziaDns,
    };

String serviceDescription(ServiceContainer service, AppLocalizations l10n) =>
    switch (service) {
      ServiceContainer.sftp => l10n.serviceSftpMessage,
      ServiceContainer.socks5Proxy => l10n.serviceSocks5Message,
      ServiceContainer.mtProxy => l10n.serviceMtProxyMessage,
      ServiceContainer.telemt => l10n.serviceTelemtMessage,
      ServiceContainer.tProxy => l10n.serviceTProxyMessage,
      ServiceContainer.torWebsite => l10n.serviceTorWebsiteMessage,
      ServiceContainer.amneziaDns => l10n.serviceAmneziaDnsMessage,
    };

/// No glyphs of their own: the icon font is a generated subset.
IconData serviceIcon(ServiceContainer service) => switch (service) {
  ServiceContainer.sftp => AppIcons.iconStorage,
  ServiceContainer.socks5Proxy => AppIcons.transport,
  ServiceContainer.mtProxy ||
  ServiceContainer.telemt ||
  ServiceContainer.tProxy => AppIcons.iconChat,
  ServiceContainer.torWebsite => AppIcons.dns,
  ServiceContainer.amneziaDns => AppIcons.transportOther,
};
