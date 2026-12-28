import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/navigation_tabs.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reorder_run.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_tab_look.dart';

/// The bar as it will stand: a place is chosen where it is drawn, and a hold
/// carries its tab to another.
class NavigationPanelSettings extends StatelessWidget {
  const NavigationPanelSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return AppSection(
      label: l10n.appearanceNavigation,
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppStageWell.picture(picture: _PanelPreview()),
            SizedBox(height: spacing.sm),
            Text(
              l10n.appearanceNavigationHint,
              textAlign: TextAlign.center,
              style: context.typography.label.copyWith(
                color: context.colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Every place of the bar at the size of a press.
class _PanelPreview extends ConsumerWidget {
  const _PanelPreview();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final places = ref.watch(navigationTabsControllerProvider).places;
    var empty = 0;
    // An empty place is keyed by its count among the empty ones.
    final ids = <Object>[for (final tab in places) tab ?? ('empty', empty++)];

    // Below 360 dp the bar shrinks whole, and the drop is read through the transform.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceRaised,
          borderRadius: context.radii.pillAll,
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: context.spacing.sm),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _FixedTab(tab: AppTab.home, color: colors.accentText),
              AppReorderRun(
                ids: ids,
                axis: Axis.horizontal,
                extent: kMinInteractiveDimension,
                crossExtent: kMinInteractiveDimension,
                builder: (context, place) =>
                    _Place(place: place, tab: places[place]),
                lifted: (context, place) => switch (places[place]) {
                  final AppTab tab => AppTabLift(tab: tab),
                  null => null,
                },
                left: const Center(child: _Ring()),
                onMove: (from, to) => unawaited(
                  ref
                      .read(navigationTabsControllerProvider.notifier)
                      .move(from, to),
                ),
              ),
              _FixedTab(tab: AppTab.settings, color: colors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

class _FixedTab extends StatelessWidget {
  const _FixedTab({required this.tab, required this.color});

  final AppTab tab;
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: kMinInteractiveDimension,
      child: Icon(tab.icon, size: AppIconSize.md, color: color),
    ),
  );
}

class _Place extends StatelessWidget {
  const _Place({required this.place, required this.tab});

  final int place;
  final AppTab? tab;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final tab = this.tab;
    final number = place + 1;

    if (tab == null) {
      return Stack(
        alignment: Alignment.center,
        children: [
          const _Ring(),
          AppGlyphButton(
            icon: AppIcons.create,
            size: AppIconSize.sm,
            color: colors.textMuted,
            tooltip: null,
            semanticLabel: l10n.appearanceNavigationPlaceEmpty(number),
            onPressed: () => unawaited(_showPlaceSheet(context, place)),
          ),
        ],
      );
    }

    return Stack(
      children: [
        AppGlyphButton(
          icon: tab.icon,
          color: colors.textSecondary,
          tooltip: null,
          semanticLabel: l10n.appearanceNavigationPlaceOf(
            tab.label(l10n),
            number,
          ),
          onPressed: () => unawaited(_showPlaceSheet(context, place)),
        ),
        const PositionedDirectional(top: 4, end: 4, child: _Gear()),
      ],
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring();

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: AppIconSize.lg + 4,
    child: DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: context.colors.textMuted, width: 1.5),
      ),
    ),
  );
}

class _Gear extends StatelessWidget {
  const _Gear();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: context.colors.surfaceRaised,
      ),
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: Icon(
          AppIcons.settings,
          size: 11,
          color: context.colors.textMuted,
        ),
      ),
    ),
  );
}

/// A free tab takes the place, and one already standing is moved or taken off.
Future<void> _showPlaceSheet(BuildContext context, int place) {
  final l10n = AppLocalizations.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final tab = container.read(navigationTabsControllerProvider).places[place];
  return showAppSheet<void>(
    context: context,
    title: tab?.label(l10n) ?? l10n.appearanceNavigationPlace(place + 1),
    builder: (context) => _PlaceSheet(place: place),
  );
}

class _PlaceSheet extends ConsumerWidget {
  const _PlaceSheet({required this.place});

  final int place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final direction = Directionality.of(context);
    final places = ref.watch(navigationTabsControllerProvider);
    final tabs = ref.read(navigationTabsControllerProvider.notifier);
    final standing = places.places[place];
    final free = places.free.toList();

    void act(Future<void> Function() change) {
      unawaited(change());
      Navigator.of(context).pop();
    }

    final choices = AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final tab in free)
            AppListTile(
              icon: tab.icon,
              title: tab.label(l10n),
              onTap: () => act(() => tabs.put(place, tab)),
            ),
        ],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (standing == null)
          choices
        else ...[
          if (free.isNotEmpty) ...[
            AppSection(label: l10n.appearanceNavigationReplace, child: choices),
            SizedBox(height: spacing.lg),
          ],
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (place > 0)
                  AppListTile(
                    icon: AppIcons.moveStartOf(direction),
                    title: l10n.appearanceNavigationTowardsHome,
                    onTap: () => act(() => tabs.move(place, place - 1)),
                  ),
                if (place < AppTab.optionalLimit - 1)
                  AppListTile(
                    icon: AppIcons.moveEndOf(direction),
                    title: l10n.appearanceNavigationTowardsSettings,
                    onTap: () => act(() => tabs.move(place, place + 1)),
                  ),
                AppListTile(
                  icon: AppIcons.close,
                  title: l10n.appearanceNavigationRemove,
                  danger: true,
                  onTap: () => act(() => tabs.put(place, null)),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
