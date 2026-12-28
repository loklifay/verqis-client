import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/key_bound_rules.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../servers/missing_server_screen.dart';
import '../servers/server_labels.dart';
import '../servers/servers_providers.dart';
import '../settings/privacy_providers.dart';
import '../traffic/app_picker.dart';
import '../traffic/key_bound_card.dart';
import '../traffic/rule_sheet.dart';
import '../traffic/traffic_providers.dart';
import 'key_rules_providers.dart';

enum _Tab { rules, apps }

/// Not a promise: the rules ride inside the config and only this client reads
/// them, which the hint says.
class KeyRulesScreen extends ConsumerStatefulWidget {
  const KeyRulesScreen({
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final String serverId;
  final String containerName;

  @override
  ConsumerState<KeyRulesScreen> createState() => _KeyRulesScreenState();
}

class _KeyRulesScreenState extends ConsumerState<KeyRulesScreen> {
  _Tab _tab = _Tab.rules;

  IssuedRulesController get _controller => ref.read(
    issuedRulesControllerProvider(
      widget.serverId,
      widget.containerName,
    ).notifier,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final server = _server();
    final rules = ref.watch(
      issuedRulesControllerProvider(widget.serverId, widget.containerName),
    );
    // Desktop paths mean nothing on the phone the key is for.
    final offersApps = !ref.watch(onDesktopHostProvider);

    if (server == null) {
      return MissingServerScreen(
        title: l10n.screenKeyRules,
        icon: AppIcons.textKey,
      );
    }

    final onRules = !(offersApps && _tab == _Tab.apps);

    return AppScreen(
      title: l10n.screenKeyRules,
      scrollable: false,
      create: [
        if (onRules)
          AppMenuItem(
            label: l10n.splitAddRule,
            icon: AppIcons.splitTunneling,
            onSelected: () => unawaited(_addRule(rules)),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSection(
            label: l10n.keyRulesIssuedBy,
            footnote: AppHint(
              title: l10n.keyRulesIssueMessage,
              rememberAs: 'key-rules',
            ),
            child: AppCard(
              padding: EdgeInsets.zero,
              child: AppListTile(
                title: rules.issuedBy.isEmpty ? server.name : rules.issuedBy,
                titlePrivacy: rules.issuedBy.isEmpty
                    ? ref.serverNamePrivacyOf(server)
                    : ruleIssuerPrivacy(rules.issuedBy),
                trailing: Icon(
                  AppIcons.rename,
                  size: AppIconSize.md,
                  color: context.colors.textMuted,
                ),
                onTap: () => unawaited(_editIssuedBy(server, rules)),
              ),
            ),
          ),
          if (offersApps) ...[
            SizedBox(height: spacing.lg),
            AppSegmented<_Tab>(
              segments: [
                AppSegment(value: _Tab.rules, label: l10n.keyRulesTabRules),
                AppSegment(value: _Tab.apps, label: l10n.keyRulesTabApps),
              ],
              value: _tab,
              onChanged: (tab) => setState(() => _tab = tab),
            ),
          ],
          SizedBox(height: spacing.md),
          Expanded(
            child: onRules
                ? _Rules(rules: rules, onChanged: _save)
                : _Apps(rules: rules, onChanged: _save),
          ),
        ],
      ),
    );
  }

  Server? _server() => ref
      .watch(serversControllerProvider)
      .value
      ?.servers
      .withId(widget.serverId);

  void _save(KeyBoundRules rules) => unawaited(_controller.save(rules));

  Future<void> _addRule(KeyBoundRules rules) async {
    final rule = await askForRule(context, ref);
    if (rule == null) return;
    _save(rules.withRule(rule));
  }

  /// Empty means the server's name, so it follows a rename.
  Future<void> _editIssuedBy(Server server, KeyBoundRules rules) async {
    final l10n = AppLocalizations.of(context);
    final typed = await showTextDialog(
      context,
      title: l10n.keyRulesIssuedBy,
      hint: server.name,
      current: rules.issuedBy,
      privacy: rules.issuedBy.isEmpty
          ? null
          : ruleIssuerPrivacy(rules.issuedBy),
    );
    _save(rules.copyWith(issuedBy: typed ?? ''));
  }
}

/// A removed rule goes at once. The toast puts the set it was taken from back.
class _Rules extends ConsumerWidget {
  const _Rules({required this.rules, required this.onChanged});

  final KeyBoundRules rules;
  final ValueChanged<KeyBoundRules> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return rules.rules.isEmpty
        ? AppEmptyState(
            icon: AppIcons.splitTunneling,
            title: l10n.keyRulesEmptyTitle,
            message: l10n.keyRulesEmptyMessage,
          )
        // Loose, so the card is as tall as its rules and scrolls past that.
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: AppCard(
                  padding: EdgeInsets.symmetric(vertical: context.spacing.sm),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: rules.rules.length,
                    itemBuilder: (context, index) => KeyRuleRow(
                      rule: rules.rules[index],
                      onRemove: () => _remove(ref, l10n, rules.rules[index]),
                    ),
                  ),
                ),
              ),
            ],
          );
  }

  void _remove(WidgetRef ref, AppLocalizations l10n, TrafficRule rule) {
    final before = rules;
    onChanged(rules.withoutRule(rule));
    ref
        .read(toastQueueProvider.notifier)
        .undoable(
          l10n.splitDeleted(1),
          description: rule.displayValue,
          descriptionPrivacy: PrivacyCategory.rules,
          undoLabel: l10n.commonUndo,
          onUndo: () => onChanged(before),
        );
  }
}

class _Apps extends StatelessWidget {
  const _Apps({required this.rules, required this.onChanged});

  final KeyBoundRules rules;
  final ValueChanged<KeyBoundRules> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSection(
          label: l10n.keyRulesAppsMode,
          footnote: AppHint(
            title: l10n.keyRulesAppsMessage,
            rememberAs: 'key-rules-apps',
          ),
          child: AppCard(
            padding: EdgeInsets.zero,
            child: AppChoiceTiles<AppsMode>(
              choices: [
                AppChoice(
                  value: AppsMode.onlyListed,
                  title: l10n.appSplitOnlyListed,
                ),
                AppChoice(
                  value: AppsMode.allExceptListed,
                  title: l10n.appSplitAllExcept,
                ),
              ],
              value: rules.appsMode == AppsMode.onlyListed
                  ? AppsMode.onlyListed
                  : AppsMode.allExceptListed,
              onChanged: (mode) => onChanged(rules.copyWith(appsMode: mode)),
            ),
          ),
        ),
        SizedBox(height: context.spacing.md),
        Expanded(
          child: AppPicker(
            selected: rules.apps,
            onToggled: (app, {required checked}) => onChanged(
              rules.copyWith(
                apps: withAppToggled(rules.apps, app, checked: checked),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
