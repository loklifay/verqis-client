import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../icons/icon_picker.dart';
import 'servers_providers.dart';

Future<void> showServerIconPicker(
  BuildContext context,
  WidgetRef ref,
  Server server,
) => showIconPicker(
  context: context,
  title: AppLocalizations.of(context).serverIconTitle,
  selected: server.icon,
  pictures: true,
  onPicked: (icon) =>
      ref.read(serversControllerProvider.notifier).setIcon(server.id, icon),
);
