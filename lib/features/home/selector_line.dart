import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_selector.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/private_text.dart';
import '../servers/server_labels.dart';
import '../servers/server_row_parts.dart';
import '../servers/servers_providers.dart';
import '../traffic/selector_providers.dart';
import '../traffic/selectors_screen.dart';
import '../traffic/traffic_providers.dart';

/// What a selector leads to now, in a word for the line under the server.
String _choiceLabel(
  TrafficSelector selector,
  Map<String, String> choices,
  List<Server> servers,
  AppLocalizations l10n,
) => switch (selector.mode) {
  SelectorMode.manual => switch (selectorPick(
    selector,
    chosen: choices[selector.id],
  )) {
    SelectorPickServer(:final serverId) =>
      servers.withId(serverId)?.name ?? l10n.selectorModeManual,
    _ => l10n.selectorServersNone,
  },
  final mode => selectorModeLabel(mode, l10n),
};

/// The second line of the server card: nothing until a selector is on.
class SelectorLine extends ConsumerWidget {
  const SelectorLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final selectors = [
      for (final selector in ref.watch(activeTrafficPolicyProvider).selectors)
        if (selector.enabled) selector,
    ];
    if (selectors.isEmpty) return const SizedBox.shrink();
    final choices = ref.watch(selectorChoicesProvider);
    final servers =
        ref.watch(serversControllerProvider).value?.servers ?? const [];
    return AppListTile(
      title: l10n.screenSelectors,
      subtitle: [
        for (final selector in selectors)
          '${selector.name}: ${_choiceLabel(selector, choices, servers, l10n)}',
      ].join(', '),
      // A selector's name and its server's share one cover.
      subtitlePrivacy: PrivacyCategory.names,
      icon: AppIcons.splitTunneling,
      flush: true,
      onTap: () => unawaited(
        showAppSheet<void>(
          context: context,
          title: l10n.screenSelectors,
          icon: AppIcons.splitTunneling,
          builder: (context) => const _SelectorSheet(),
        ),
      ),
    );
  }
}

class _SelectorSheet extends ConsumerStatefulWidget {
  const _SelectorSheet();

  @override
  ConsumerState<_SelectorSheet> createState() => _SelectorSheetState();
}

class _SelectorSheetState extends ConsumerState<_SelectorSheet> {
  String? _open;

  @override
  Widget build(BuildContext context) {
    final policy = ref.watch(activeTrafficPolicyProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final selector in policy.selectors)
          _SelectorBlock(
            selector: selector,
            open: _open == selector.id,
            onOpen: () => setState(
              () => _open = _open == selector.id ? null : selector.id,
            ),
          ),
      ],
    );
  }
}

class _SelectorBlock extends ConsumerWidget {
  const _SelectorBlock({
    required this.selector,
    required this.open,
    required this.onOpen,
  });

  final TrafficSelector selector;
  final bool open;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final choices = ref.watch(selectorChoicesProvider);
    final servers =
        ref.watch(serversControllerProvider).value?.servers ?? const [];
    void save(TrafficSelector next) => unawaited(controller.saveSelector(next));
    final chosen = switch (selectorPick(
      selector,
      chosen: choices[selector.id],
    )) {
      SelectorPickServer(:final serverId)
          when selector.mode == SelectorMode.manual =>
        serverId,
      _ => null,
    };

    final led = servers.withId(chosen);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppListTile(
          title: selector.name,
          titlePrivacy: PrivacyCategory.names,
          subtitle: _choiceLabel(selector, choices, servers, l10n),
          subtitlePrivacy: led == null ? null : ref.serverNamePrivacyOf(led),
          trailing: AppSwitch(
            value: selector.enabled,
            label: PrivateText.textOf(
              ref,
              selector.name,
              PrivacyCategory.names,
            ),
            onChanged: (enabled) => save(selector.copyWith(enabled: enabled)),
          ),
          onTap: onOpen,
        ),
        if (open) ...[
          if (selector.serverIds.isNotEmpty)
            AppListTile(
              title: l10n.selectorAutoFastest,
              icon: AppIcons.speedFirst,
              selected: selector.mode == SelectorMode.auto,
              onTap: () => save(selector.copyWith(mode: SelectorMode.auto)),
            ),
          for (final server in servers.withIds(selector.serverIds))
            AppListTile(
              title: server.name,
              titlePrivacy: ref.serverNamePrivacyOf(server),
              leading: ServerMarkIcon(
                server: server,
                size: AppIconSize.md,
                color: colors.textSecondary,
              ),
              selected: chosen == server.id,
              trailing: chosen == server.id ? const Icon(AppIcons.check) : null,
              onTap: () {
                unawaited(
                  ref
                      .read(selectorChoicesProvider.notifier)
                      .choose(selector.id, server.id),
                );
                if (selector.mode != SelectorMode.manual) {
                  save(selector.copyWith(mode: SelectorMode.manual));
                }
              },
            ),
          AppListTile(
            title: l10n.selectorModeDirect,
            icon: AppIcons.transport,
            selected: selector.mode == SelectorMode.direct,
            onTap: () => save(selector.copyWith(mode: SelectorMode.direct)),
          ),
          AppListTile(
            title: l10n.selectorModeBlock,
            icon: AppIcons.appBlock,
            selected: selector.mode == SelectorMode.block,
            onTap: () => save(selector.copyWith(mode: SelectorMode.block)),
          ),
        ],
      ],
    );
  }
}
