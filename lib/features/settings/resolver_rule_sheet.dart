import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/ip/local_networks.dart';
import '../../core/result.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_field.dart';
import '../networks/trusted_networks_providers.dart';
import 'privacy_providers.dart';
import 'settings_profiles_providers.dart';
import '../traffic/rule_labels.dart';
import '../traffic/traffic_providers.dart';

/// A null [rule] writes a new one. No direction here: where traffic goes is the
/// traffic rules' business, this says only who is asked for the address.
Future<void> showResolverRuleSheet(
  BuildContext context,
  WidgetRef ref, {
  ResolverRule? rule,
}) async {
  final l10n = AppLocalizations.of(context);
  final SettingsTarget target = (profileId: ref.read(editedProfileIdProvider));
  final written = await showAppSheet<ResolverRule>(
    context: context,
    title: rule == null ? l10n.dnsResolverRuleAdd : l10n.dnsResolverRuleEdit,
    builder: (context) => _ResolverRuleForm(rule: rule),
  );
  if (written == null || !context.mounted) return;
  if (rule != null && written.sameAs(rule)) return;

  final toasts = ref.read(toastQueueProvider.notifier);
  switch (await ref
      .read(trafficPolicyControllerProvider.notifier)
      .saveResolverRule(written, replaced: rule, target: target)) {
    case Success():
      toasts.success(
        rule == null ? l10n.dnsResolverRuleAdded : l10n.dnsResolverRuleSaved,
      );
    case Failure(:final failure):
      toasts.failure(failure, l10n);
  }
}

class _ResolverRuleForm extends ConsumerStatefulWidget {
  const _ResolverRuleForm({required this.rule});

  final ResolverRule? rule;

  @override
  ConsumerState<_ResolverRuleForm> createState() => _ResolverRuleFormState();
}

class _ResolverRuleFormState extends ConsumerState<_ResolverRuleForm> {
  late final TextEditingController _value = TextEditingController(
    text: widget.rule?.displayValue ?? '',
  );
  late final TextEditingController _resolver = TextEditingController(
    text: switch (widget.rule) {
      final rule? when !rule.asksNetwork => rule.resolver,
      _ => '',
    },
  );

  late RuleKind _kind = widget.rule?.kind ?? RuleKind.zone;
  late bool _network = widget.rule?.asksNetwork ?? false;
  String? _nameError;
  String? _resolverError;

  @override
  void dispose() {
    _value.dispose();
    _resolver.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final gateway = ref
        .watch(currentNetworkProvider)
        .value
        ?.fingerprint
        .gateway;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSection(
          label: l10n.ruleKind,
          child: AppChoiceList<RuleKind>(
            flush: true,
            choices: [
              for (final kind in const [RuleKind.zone, RuleKind.domain])
                AppChoice(
                  value: kind,
                  title: ruleKindLabel(kind, l10n),
                  caption: ruleKindHint(kind, l10n),
                ),
            ],
            value: _kind,
            onChanged: (kind) => setState(() {
              _kind = kind;
              _nameError = null;
            }),
          ),
        ),
        SizedBox(height: spacing.lg),
        AppTextField(
          controller: _value,
          privacy: PrivacyCategory.rules,
          header: l10n.ruleValue,
          hint: ruleKindExample(_kind, l10n),
          errorText: _nameError,
          monospace: true,
          autofocus: widget.rule == null,
          onChanged: (_) => setState(() => _nameError = null),
        ),
        SizedBox(height: spacing.lg),
        AppSection(
          label: l10n.dnsResolverRuleResolver,
          child: AppChoiceList<bool>(
            flush: true,
            choices: [
              AppChoice(value: false, title: l10n.dnsResolverRuleAddress),
              AppChoice(
                value: true,
                title: l10n.dnsResolverRuleNetwork,
                caption: l10n.dnsResolverRuleNetworkMessage,
              ),
            ],
            value: _network,
            onChanged: (network) => setState(() {
              _network = network;
              _resolverError = null;
            }),
          ),
        ),
        if (!_network) ...[
          SizedBox(height: spacing.sm),
          AppTextField(
            controller: _resolver,
            privacy: PrivacyCategory.addresses,
            hint: l10n.dnsResolverRuleResolverHint,
            errorText: _resolverError,
            monospace: true,
            onChanged: (_) => setState(() => _resolverError = null),
            onSubmitted: (_) => _submit(l10n),
          ),
          if (gateway != null && resolverAddress(gateway) != null) ...[
            SizedBox(height: spacing.sm),
            AppButton(
              label: l10n.dnsResolverRuleLocalZone,
              variant: AppButtonVariant.tonal,
              onPressed: () => _localZone(gateway),
            ),
          ],
        ],
        if (_network || isLanHost(_resolver.text.trim())) ...[
          SizedBox(height: spacing.sm),
          AppHint(title: l10n.dnsResolverRuleLocalNote),
        ],
        SizedBox(height: spacing.xl),
        AppButton(
          label: widget.rule == null ? l10n.commonAdd : l10n.commonSave,
          expand: true,
          onPressed: () => _submit(l10n),
        ),
      ],
    );
  }

  /// The gateway most often answers for a home network's own zone. Both fields stay editable.
  void _localZone(String gateway) {
    setState(() {
      _kind = RuleKind.zone;
      _network = false;
      if (_value.text.trim().isEmpty) _value.text = 'lan';
      _resolver.text = gateway;
      _nameError = null;
      _resolverError = null;
    });
  }

  /// Each half is checked on its own so the sheet can say which one is wrong.
  void _submit(AppLocalizations l10n) {
    final name = normalizeRuleValue(_kind, _value.text);
    final resolver = _network
        ? networkResolver
        : resolverAddress(_resolver.text);
    if (name == 'local' || (name?.endsWith('.local') ?? false)) {
      setState(() => _nameError = l10n.dnsResolverRuleLocalMdns);
      return;
    }
    if (name == null || resolver == null) {
      setState(() {
        _nameError = name == null ? l10n.dnsRefusedInvalid : null;
        _resolverError = resolver == null
            ? l10n.dnsResolverRuleInvalidResolver
            : null;
      });
      return;
    }

    final rule = ResolverRule(
      kind: _kind,
      value: name,
      resolver: resolver,
      enabled: widget.rule?.enabled ?? true,
    );
    final policy = ref.read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    if (rule != widget.rule && policy.resolverRules.contains(rule)) {
      setState(() => _nameError = l10n.dnsResolverRuleDuplicate);
      return;
    }
    Navigator.of(context).pop(rule);
  }
}
