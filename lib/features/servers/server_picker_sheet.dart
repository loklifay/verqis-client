import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/geo/country_names.dart';
import '../../domain/server/server.dart';

import '../../domain/server/server_catalog.dart';
import '../../domain/settings/privacy.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_sheet.dart';
import 'catalog_rows.dart';
import 'server_group_tile.dart';
import '../icons/chosen_icon_view.dart';
import 'server_shelf_bar.dart';
import 'server_shelves.dart';
import 'servers_providers.dart';

/// The id of the server picked from the catalog, its groups opening in place.
/// Null when dismissed.
Future<String?> pickServer(
  BuildContext context, {
  required String title,
  required String selectedId,
}) => showAppSheet<String>(
  context: context,
  title: title,
  scrolls: false,
  builder: (context) => _ServerPicker(selectedId: selectedId),
);

class _ServerPicker extends ConsumerStatefulWidget {
  const _ServerPicker({required this.selectedId});

  final String selectedId;

  @override
  ConsumerState<_ServerPicker> createState() => _ServerPickerState();
}

class _ServerPickerState extends ConsumerState<_ServerPicker> {
  /// Only the group holding the chosen server starts open.
  late Set<String> _expanded = {
    ?ref
        .read(serversControllerProvider)
        .value
        ?.catalog
        .groupOf(widget.selectedId)
        ?.id,
  };

  Map<String, ServerShelf> _shelves = const {};

  void _flip(String groupId) => setState(
    () => _expanded = _expanded.contains(groupId)
        ? {..._expanded}.difference({groupId})
        : {..._expanded, groupId},
  );

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(serversControllerProvider).value;
    final names =
        ref
            .watch(
              countryNamesProvider(
                Localizations.localeOf(context).languageCode,
              ),
            )
            .value ??
        CountryNames.none;
    final rows = catalogRows(
      snapshot?.catalog ?? ServerCatalog.empty,
      snapshot?.servers ?? const <Server>[],
      expanded: _expanded,
      names: names,
      shelves: _shelves,
    );

    return ListView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      itemCount: rows.length,
      itemBuilder: (context, index) => switch (rows[index]) {
        CatalogServerRow(:final server, :final inGroup) => Padding(
          padding: EdgeInsetsDirectional.only(
            start: inGroup ? context.spacing.lg : 0,
          ),
          child: AppChoiceRow<String>(
            choice: AppChoice(
              value: server.id,
              title: server.name,
              caption: server.hostName,
              leading: ChosenIconView(icon: server.icon, size: AppIconSize.md),
              titlePrivacy: serverNamePrivacy(
                server,
                group: snapshot?.catalog.groupOf(server.id),
              ),
              captionPrivacy: PrivacyCategory.addresses,
            ),
            selected: server.id == widget.selectedId,
            onTap: () => Navigator.of(context).pop(server.id),
          ),
        ),
        final CatalogShelvesRow row => CatalogShelvesTile(
          row: row,
          names: names,
          onChosen: (shelf) =>
              setState(() => _shelves = {..._shelves, row.group.id: shelf}),
        ),
        final CatalogGroupRow row => CatalogGroupTile(
          row: row,
          holdsActive: row.group.serverIds.contains(widget.selectedId),
          onTap: () => _flip(row.group.id),
        ),
      },
    );
  }
}
