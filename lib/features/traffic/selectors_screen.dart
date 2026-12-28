import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_selector.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../servers/server_labels.dart';
import '../servers/server_row_parts.dart';
import '../servers/servers_providers.dart';
import 'app_picker.dart';
import 'traffic_providers.dart';

/// Only XRay leads a selector's traffic: the other engines carry one server.
bool _leadsSelector(Server server) =>
    server.defaultContainer?.protocolConfig is XrayProtocolConfig;

String selectorModeLabel(SelectorMode mode, AppLocalizations l10n) =>
    switch (mode) {
      SelectorMode.manual => l10n.selectorModeManual,
      SelectorMode.auto => l10n.selectorModeAuto,
      SelectorMode.direct => l10n.selectorModeDirect,
      SelectorMode.block => l10n.selectorModeBlock,
    };

TrafficSelector? _selectorNamed(TrafficPolicy policy, String id) {
  for (final selector in policy.selectors) {
    if (selector.id == id) return selector;
  }
  return null;
}

class SelectorsScreen extends ConsumerWidget {
  const SelectorsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final controller = ref.read(trafficPolicyControllerProvider.notifier);

    Future<void> add() async {
      final selector = TrafficSelector.named(l10n.selectorNewName);
      await controller.saveSelector(selector);
      if (!context.mounted) return;
      unawaited(
        GoRouter.of(context).push(AppRoutes.selectorEditor, extra: selector.id),
      );
    }

    return AppScreen(
      title: l10n.screenSelectors,
      actions: [
        AppScreenAction(
          icon: AppIcons.addGroup,
          tooltip: l10n.selectorsAdd,
          onPressed: () => unawaited(add()),
        ),
      ],
      child: policy.selectors.isEmpty
          ? AppEmptyState(
              title: l10n.selectorsEmpty,
              message: l10n.selectorsEmptyMessage,
              icon: AppIcons.splitTunneling,
              actionLabel: l10n.selectorsAdd,
              onAction: () => unawaited(add()),
            )
          : AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final selector in policy.selectors)
                    _SelectorRow(selector: selector),
                ],
              ),
            ),
    );
  }
}

class _SelectorRow extends ConsumerWidget {
  const _SelectorRow({required this.selector});

  final TrafficSelector selector;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppListTile(
      title: selector.name,
      titlePrivacy: PrivacyCategory.names,
      subtitle: selectorModeLabel(selector.mode, l10n),
      icon: AppIcons.splitTunneling,
      trailing: AppSwitch(
        value: selector.enabled,
        label: PrivateText.textOf(ref, selector.name, PrivacyCategory.names),
        onChanged: (enabled) => unawaited(
          ref
              .read(trafficPolicyControllerProvider.notifier)
              .saveSelector(selector.copyWith(enabled: enabled)),
        ),
      ),
      onTap: () => unawaited(
        GoRouter.of(context).push(AppRoutes.selectorEditor, extra: selector.id),
      ),
    );
  }
}

class SelectorEditorScreen extends ConsumerWidget {
  const SelectorEditorScreen({required this.selectorId, super.key});

  final String selectorId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final selector = _selectorNamed(policy, selectorId);
    if (selector == null) {
      return AppScreen(
        title: l10n.screenSelectors,
        child: AppEmptyState(title: l10n.selectorGone),
      );
    }
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    void save(TrafficSelector next) => unawaited(controller.saveSelector(next));
    final onDesktop = ref.watch(onDesktopHostProvider);
    final groups = [
      for (final group in policy.groups)
        if (group.selectorId == selector.id) group,
    ];
    final apps = selector.appsFor(onDesktop: onDesktop);

    return AppScreen(
      title: selector.name,
      titlePrivacy: PrivacyCategory.names,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: spacing.lg,
        children: [
          _NameField(selector: selector, onSaved: save),
          AppSection(
            label: l10n.selectorMode,
            child: AppChoiceList<SelectorMode>(
              choices: [
                AppChoice(
                  value: SelectorMode.manual,
                  icon: AppIcons.server,
                  title: l10n.selectorModeManual,
                ),
                AppChoice(
                  value: SelectorMode.auto,
                  icon: AppIcons.speedFirst,
                  title: l10n.selectorModeAuto,
                ),
                AppChoice(
                  value: SelectorMode.direct,
                  icon: AppIcons.transport,
                  title: l10n.selectorModeDirect,
                ),
                AppChoice(
                  value: SelectorMode.block,
                  icon: AppIcons.appBlock,
                  title: l10n.selectorModeBlock,
                ),
              ],
              value: selector.mode,
              onChanged: (mode) => save(selector.copyWith(mode: mode)),
            ),
          ),
          if (selector.mode == SelectorMode.manual ||
              selector.mode == SelectorMode.auto)
            AppSection(
              label: l10n.selectorServers,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    AppListTile(
                      title: selector.serverIds.isEmpty
                          ? l10n.selectorServersNone
                          : l10n.selectorServersCount(
                              selector.serverIds.length,
                            ),
                      subtitle: l10n.selectorServersXrayOnly,
                      icon: AppIcons.server,
                      onTap: () =>
                          unawaited(_pickMembers(context, ref, selector, save)),
                    ),
                    if (selector.mode == SelectorMode.auto)
                      AppListTile(
                        title: l10n.selectorModeAuto,
                        subtitle: switch (selector.autoPick) {
                          SelectorAutoPick.session => l10n.selectorAutoSession,
                          SelectorAutoPick.dynamic => l10n.selectorAutoDynamic,
                        },
                        icon: AppIcons.speedFirst,
                        onTap: () =>
                            unawaited(_editAuto(context, selector, save)),
                      ),
                  ],
                ),
              ),
            ),
          AppSection(
            label: l10n.selectorTargets,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  AppListTile(
                    title: l10n.selectorSites,
                    subtitle: groups.isEmpty
                        ? l10n.selectorNone
                        : groups.map((group) => group.name).join(', '),
                    subtitlePrivacy: groups.isEmpty
                        ? null
                        : PrivacyCategory.rules,
                    icon: AppIcons.site,
                    onTap: () =>
                        unawaited(_pickGroups(context, ref, selector, policy)),
                  ),
                  AppListTile(
                    title: l10n.selectorApps,
                    subtitle: apps.isEmpty
                        ? l10n.selectorNone
                        : l10n.selectorAppsCount(apps.length),
                    icon: AppIcons.application,
                    onTap: () => unawaited(
                      _pickApps(context, selector, save, onDesktop: onDesktop),
                    ),
                  ),
                  AppSwitchTile(
                    title: l10n.selectorMatchAll,
                    subtitle: l10n.selectorMatchAllMessage,
                    icon: AppIcons.splitTunneling,
                    value: selector.match == SelectorMatch.all,
                    onChanged: (all) => save(
                      selector.copyWith(
                        match: all ? SelectorMatch.all : SelectorMatch.any,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (selector.match == SelectorMatch.all &&
              selector.hasApps &&
              apps.isEmpty)
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.selectorAppsElsewhere,
            ),
          AppButton(
            label: l10n.selectorDelete,
            variant: AppButtonVariant.danger,
            onPressed: () => _delete(context, ref, selector),
          ),
        ],
      ),
    );
  }
}

Future<void> _delete(
  BuildContext context,
  WidgetRef ref,
  TrafficSelector selector,
) async {
  final l10n = AppLocalizations.of(context);
  final controller = ref.read(trafficPolicyControllerProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);
  switch (await controller.removeSelector(selector.id)) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
    case Success(value: final removed):
      if (context.mounted) GoRouter.of(context).pop();
      toasts.undoable(
        l10n.selectorDeleted,
        description: selector.name,
        descriptionPrivacy: PrivacyCategory.names,
        undoLabel: l10n.commonUndo,
        onUndo: () async {
          if (await controller.putBackSelector(removed) case Failure(
            :final failure,
          )) {
            toasts.failure(failure, l10n);
          }
        },
      );
  }
}

class _NameField extends StatefulWidget {
  const _NameField({required this.selector, required this.onSaved});

  final TrafficSelector selector;
  final ValueChanged<TrafficSelector> onSaved;

  @override
  State<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<_NameField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.selector.name,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppTextField(
      header: l10n.selectorName,
      controller: _controller,
      privacy: PrivacyCategory.names,
      onCommit: (value) {
        final name = value.trim();
        if (name.isEmpty) return false;
        widget.onSaved(widget.selector.copyWith(name: name));
        return true;
      },
    );
  }
}

Future<void> _pickMembers(
  BuildContext context,
  WidgetRef ref,
  TrafficSelector selector,
  ValueChanged<TrafficSelector> save,
) {
  final l10n = AppLocalizations.of(context);
  return showAppSheet<void>(
    context: context,
    title: l10n.selectorServers,
    scrolls: false,
    builder: (context) => _MembersSheet(selectorId: selector.id),
  );
}

class _MembersSheet extends ConsumerWidget {
  const _MembersSheet({required this.selectorId});

  final String selectorId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final selector = _selectorNamed(policy, selectorId);
    if (selector == null) return const SizedBox.shrink();
    final servers = [
      for (final server
          in ref.watch(serversControllerProvider).value?.servers ??
              const <Server>[])
        if (_leadsSelector(server)) server,
    ];
    final members = selector.serverIds.toSet();
    final colors = context.colors;
    return ListView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.symmetric(horizontal: context.spacing.lg),
      itemCount: servers.length,
      itemBuilder: (context, index) {
        final server = servers[index];
        return AppCheckboxTile(
          title: server.name,
          titlePrivacy: ref.serverNamePrivacyOf(server),
          leading: ServerMarkIcon(
            server: server,
            size: AppIconSize.md,
            color: colors.textSecondary,
          ),
          value: members.contains(server.id),
          onChanged: (checked) => unawaited(
            ref
                .read(trafficPolicyControllerProvider.notifier)
                .saveSelector(
                  selector.copyWith(
                    serverIds: [
                      for (final id in selector.serverIds)
                        if (id != server.id) id,
                      if (checked) server.id,
                    ],
                  ),
                ),
          ),
        );
      },
    );
  }
}

Future<void> _editAuto(
  BuildContext context,
  TrafficSelector selector,
  ValueChanged<TrafficSelector> save,
) {
  final l10n = AppLocalizations.of(context);
  return showAppSheet<void>(
    context: context,
    title: l10n.selectorModeAuto,
    builder: (context) => _AutoSheet(selector: selector, onSaved: save),
  );
}

class _AutoSheet extends StatefulWidget {
  const _AutoSheet({required this.selector, required this.onSaved});

  final TrafficSelector selector;
  final ValueChanged<TrafficSelector> onSaved;

  @override
  State<_AutoSheet> createState() => _AutoSheetState();
}

class _AutoSheetState extends State<_AutoSheet> {
  late TrafficSelector _selector = widget.selector;
  late final TextEditingController _url = TextEditingController(
    text: widget.selector.probeUrl ?? '',
  );

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  void _save(TrafficSelector next) {
    setState(() => _selector = next);
    widget.onSaved(next);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: context.spacing.md,
      children: [
        AppChoiceList<SelectorAutoPick>(
          choices: [
            AppChoice(
              value: SelectorAutoPick.session,
              title: l10n.selectorAutoSession,
              description: l10n.selectorAutoSessionMessage,
            ),
            AppChoice(
              value: SelectorAutoPick.dynamic,
              title: l10n.selectorAutoDynamic,
              description: l10n.selectorAutoDynamicMessage,
            ),
          ],
          value: _selector.autoPick,
          onChanged: (pick) => _save(_selector.copyWith(autoPick: pick)),
        ),
        if (_selector.autoPick == SelectorAutoPick.dynamic)
          AppTextField(
            header: l10n.selectorProbeUrl,
            hint: defaultSelectorProbeUrl,
            controller: _url,
            onCommit: (value) {
              final url = value.trim();
              final parsed = Uri.tryParse(url);
              if (url.isNotEmpty &&
                  (parsed == null ||
                      !parsed.isScheme('https') && !parsed.isScheme('http') ||
                      parsed.host.isEmpty)) {
                return false;
              }
              _save(
                url.isEmpty
                    ? _selector.copyWith(clearProbeUrl: true)
                    : _selector.copyWith(probeUrl: url),
              );
              return true;
            },
          ),
      ],
    );
  }
}

Future<void> _pickGroups(
  BuildContext context,
  WidgetRef ref,
  TrafficSelector selector,
  TrafficPolicy policy,
) {
  final l10n = AppLocalizations.of(context);
  return showAppSheet<void>(
    context: context,
    title: l10n.selectorSites,
    builder: (context) => _GroupsSheet(selectorId: selector.id),
  );
}

class _GroupsSheet extends ConsumerWidget {
  const _GroupsSheet({required this.selectorId});

  final String selectorId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    if (policy.groups.isEmpty) {
      return AppEmptyState(
        title: l10n.selectorSitesEmpty,
        message: l10n.selectorSitesEmptyMessage,
      );
    }
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    return Column(
      children: [
        for (final group in policy.groups)
          AppCheckboxTile(
            title: group.name,
            titlePrivacy: PrivacyCategory.rules,
            value: group.selectorId == selectorId,
            onChanged: (checked) => unawaited(
              controller.setGroupSelector(
                group.id,
                checked ? selectorId : null,
              ),
            ),
          ),
      ],
    );
  }
}

Future<void> _pickApps(
  BuildContext context,
  TrafficSelector selector,
  ValueChanged<TrafficSelector> save, {
  required bool onDesktop,
}) {
  final l10n = AppLocalizations.of(context);
  return showAppSheet<void>(
    context: context,
    title: l10n.selectorApps,
    scrolls: false,
    builder: (context) =>
        _AppsSheet(selector: selector, onSaved: save, onDesktop: onDesktop),
  );
}

class _AppsSheet extends StatefulWidget {
  const _AppsSheet({
    required this.selector,
    required this.onSaved,
    required this.onDesktop,
  });

  final TrafficSelector selector;
  final ValueChanged<TrafficSelector> onSaved;
  final bool onDesktop;

  @override
  State<_AppsSheet> createState() => _AppsSheetState();
}

class _AppsSheetState extends State<_AppsSheet> {
  late TrafficSelector _selector = widget.selector;

  @override
  Widget build(BuildContext context) => AppPicker(
    selected: _selector.appsFor(onDesktop: widget.onDesktop),
    onToggled: (app, {required checked}) {
      final apps = [
        for (final each in _selector.appsFor(onDesktop: widget.onDesktop))
          if (each != app) each,
        if (checked) app,
      ];
      final next = widget.onDesktop
          ? _selector.copyWith(appPaths: apps)
          : _selector.copyWith(appPackages: apps);
      setState(() => _selector = next);
      widget.onSaved(next);
    },
  );
}
