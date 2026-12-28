import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/platform/system_channel.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/traffic/key_bound_rules.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/privacy_providers.dart';
import '../settings/settings_providers.dart';
import 'apps_providers.dart';
import 'rule_labels.dart';

/// Worded as «not editable here»: the same document opens in `wg-quick`
/// without any of these rules. A sliver, as a key may bring thousands.
class KeyBoundRulesSliver extends ConsumerWidget {
  const KeyBoundRulesSliver({
    required this.rules,
    required this.protocol,
    required this.routesNames,
    this.systemDns = false,
    super.key,
  });

  final KeyBoundRules rules;
  final VpnProtocol? protocol;
  final bool routesNames;

  /// Whether the session asks the network's resolvers, see [systemDnsActs].
  final bool systemDns;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: AppSectionHeader(title: l10n.keyRulesCardTitle, flush: true),
        ),
        DecoratedSliver(
          decoration: BoxDecoration(
            color: context.colors.surface,
            borderRadius: context.radii.lgAll,
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: _KeyCardHead(
                  subtitle: _keyRulesIssuer(ref, rules, l10n),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.only(bottom: spacing.sm),
                sliver: SliverList.builder(
                  itemCount: rules.rules.length,
                  itemBuilder: (context, index) {
                    final rule = rules.rules[index];
                    return KeyRuleRow(
                      rule: rule,
                      // A key carries no condition on a rule.
                      reason: kindUnsupportedReason(
                        rule,
                        protocol: protocol,
                        routesNames: routesNames,
                        systemDns: systemDns,
                        matchesCategories: ref.watch(
                          serviceMatchesCategoriesProvider,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(top: spacing.sm),
          sliver: SliverToBoxAdapter(
            child: AppHint(title: l10n.keyRulesNotEnforced),
          ),
        ),
      ],
    );
  }
}

/// No switch or bin: this rule is not this device's to change.
class KeyRuleRow extends ConsumerWidget {
  const KeyRuleRow({required this.rule, this.reason, this.onRemove, super.key});

  final TrafficRule rule;
  final RuleUnsupportedReason? reason;

  /// Set only where the set is being written — the screen that issues a key.
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final unsupported = reason;

    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        spacing.lg,
        spacing.xs,
        onRemove == null ? spacing.lg : spacing.sm,
        spacing.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                PrivateText(
                  rule.displayValue,
                  category: PrivacyCategory.rules,
                  style: context.typography.body,
                ),
                SizedBox(height: spacing.xs),
                Text(
                  ruleSubtitle(
                    rule,
                    unsupported,
                    l10n,
                    bypass: ref.watch(dpiBypassEnabledControllerProvider),
                  ),
                  style: context.typography.label.copyWith(
                    color: unsupported == null
                        ? colors.textMuted
                        : colors.warning,
                  ),
                ),
              ],
            ),
          ),
          if (onRemove case final VoidCallback remove)
            AppGlyphButton(
              icon: AppIcons.delete,
              extent: _touchTarget,
              color: colors.danger,
              onPressed: remove,
              tooltip: l10n.commonDelete,
            ),
        ],
      ),
    );
  }

  static const double _touchTarget = 40;
}

/// A package missing from this phone gets its own row: a name that matched
/// nothing would read as a rule that works.
class KeyBoundAppsCard extends ConsumerWidget {
  const KeyBoundAppsCard({
    required this.rules,
    required this.policy,
    super.key,
  });

  final KeyBoundRules rules;
  final TrafficPolicy policy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final installed = ref.watch(installedAppsProvider).value;
    final names = <String, String>{
      for (final app in installed ?? const <InstalledApp>[])
        app.packageName: app.label,
    };

    return _KeyCard(
      title: l10n.keyAppsCardTitle,
      subtitle: _keyRulesIssuer(ref, rules, l10n),
      footer: keyOverridesApps(policy, rules)
          ? l10n.keyAppsOverridesDevice
          : l10n.keyRulesNotEnforced,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(spacing.lg, 0, spacing.lg, 0),
          child: Text(
            rules.appsMode == AppsMode.onlyListed
                ? l10n.appSplitOnlyListed
                : l10n.appSplitAllExcept,
            style: context.typography.label.copyWith(color: colors.accentText),
          ),
        ),
        for (final package in rules.apps)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              spacing.lg,
              spacing.xs,
              spacing.lg,
              spacing.xs,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  names[package] ?? package,
                  style: context.typography.body,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                SizedBox(height: spacing.xs),
                Text(
                  // Until the catalogue is read no package is called missing.
                  installed == null || names.containsKey(package)
                      ? package
                      : '$package · ${l10n.keyAppsMissing}',
                  style: context.typography.label.copyWith(
                    color: installed == null || names.containsKey(package)
                        ? colors.textMuted
                        : colors.warning,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

String _keyRulesIssuer(
  WidgetRef ref,
  KeyBoundRules rules,
  AppLocalizations l10n,
) => rules.issuedBy.isEmpty
    ? l10n.keyRulesIssuedByAnonymous
    : l10n.keyRulesIssuedByNamed(_issuerOf(ref, rules));

String keyRuleOverriddenLabel(
  WidgetRef ref,
  KeyBoundRules rules,
  AppLocalizations l10n,
) => rules.issuedBy.isEmpty
    ? l10n.keyRuleOverridden
    : l10n.keyRuleOverriddenBy(_issuerOf(ref, rules));

String _issuerOf(WidgetRef ref, KeyBoundRules rules) =>
    PrivateText.textOf(ref, rules.issuedBy, ruleIssuerPrivacy(rules.issuedBy));

class _KeyCard extends StatelessWidget {
  const _KeyCard({
    required this.title,
    required this.subtitle,
    required this.footer,
    required this.children,
  });

  final String title;
  final String subtitle;
  final String footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return AppSection(
      label: title,
      footnote: AppHint(title: footer),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _KeyCardHead(subtitle: subtitle),
            ...children,
            SizedBox(height: context.spacing.sm),
          ],
        ),
      ),
    );
  }
}

class _KeyCardHead extends StatelessWidget {
  const _KeyCardHead({required this.subtitle});

  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    return Padding(
      padding: EdgeInsets.all(spacing.lg),
      child: Row(
        children: [
          Icon(
            AppIcons.textKey,
            size: AppIconSize.md,
            color: colors.accentText,
          ),
          SizedBox(width: spacing.sm),
          Expanded(
            child: Text(
              subtitle,
              style: context.typography.label.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
