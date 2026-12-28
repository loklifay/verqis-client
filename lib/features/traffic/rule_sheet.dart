import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/geo/geo_sets.dart';
import '../../data/traffic/dpi_engine_plan.dart';
import '../../data/traffic/site_list_codec.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../servers/port_labels.dart';
import '../servers/servers_providers.dart';
import '../settings/privacy_providers.dart';
import '../settings/settings_providers.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import 'category_icon.dart';
import 'rule_direction_field.dart';
import 'rule_labels.dart';
import 'traffic_providers.dart';

/// Hands the rule back without storing it. [groups] empty leaves the
/// category out of the form.
Future<TrafficRule?> askForRule(
  BuildContext context,
  WidgetRef ref, {
  List<RuleGroup> groups = const [],
  RuleDirection direction = RuleDirection.tunnel,
}) async => (await _askForRules(
  context,
  ref,
  groups: groups,
  direction: direction,
  manyAtOnce: false,
  offersFlow: false,
))?.firstOrNull;

Future<List<TrafficRule>?> _askForRules(
  BuildContext context,
  WidgetRef ref, {
  required List<RuleGroup> groups,
  required RuleDirection direction,
  required bool manyAtOnce,
  required bool offersFlow,
}) => showAppSheet<List<TrafficRule>>(
  context: context,
  title: AppLocalizations.of(context).splitAddRule,
  builder: (context) => _RuleForm(
    groups: groups,
    direction: direction,
    manyAtOnce: manyAtOnce,
    offersFlow: offersFlow,
    sets: ref.read(geoSetsProvider).value ?? GeoSets.empty,
  ),
);

Future<void> showRuleSheet(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final policy = ref.read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
  final rules = await _askForRules(
    context,
    ref,
    // A hand-filed rule in a fetched category is gone on the next fetch.
    groups: [
      for (final group in policy.groups)
        if (!group.isFetched) group,
    ],
    // A rule that goes where everything else goes changes nothing.
    direction: policy.listedDirection,
    manyAtOnce: true,
    offersFlow: true,
  );
  if (rules == null || rules.isEmpty || !context.mounted) return;

  final toasts = ref.read(toastQueueProvider.notifier);
  final controller = ref.read(trafficPolicyControllerProvider.notifier);
  if (rules case [final rule]) {
    await controller.addRule(rule);
    toasts.success(l10n.splitRuleAdded);
    return;
  }
  switch (await controller.importRules(rules, replace: false)) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
    case Success():
      toasts.success(l10n.splitRulesImported(rules.length));
  }
}

class _RuleForm extends ConsumerStatefulWidget {
  const _RuleForm({
    required this.groups,
    required this.direction,
    required this.manyAtOnce,
    required this.offersFlow,
    required this.sets,
  });

  final List<RuleGroup> groups;
  final RuleDirection direction;

  /// Offers the pasted list beside the one rule. A key carries rules one by one.
  final bool manyAtOnce;

  /// Only a device's own rules: a key or a server's list has no field for it.
  final bool offersFlow;

  /// A rule may only name one of these: the core refuses the whole config over
  /// a set it cannot find, when the tunnel is raised.
  final GeoSets sets;

  @override
  ConsumerState<_RuleForm> createState() => _RuleFormState();
}

class _RuleFormState extends ConsumerState<_RuleForm> {
  final TextEditingController _value = TextEditingController();

  final TextEditingController _sample = TextEditingController();

  final TextEditingController _ports = TextEditingController();

  RuleKind _kind = RuleKind.zone;
  bool _list = false;
  late RuleDirection _direction = widget.direction;
  _Network _network = _Network.any;
  String? _group;
  String? _error;
  String? _portsError;

  @override
  void dispose() {
    _value.dispose();
    _sample.dispose();
    _ports.dispose();
    super.dispose();
  }

  bool _flowShownWith({required bool enabled}) =>
      enabled && widget.offersFlow && !_list;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final flows = _flowShownWith(
      enabled: ref.watch(ruleFlowConditionsControllerProvider),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.manyAtOnce) ...[
          AppSegmented<bool>(
            segments: [
              AppSegment(value: false, label: l10n.ruleOne),
              AppSegment(value: true, label: l10n.ruleMany),
            ],
            value: _list,
            onChanged: (list) => setState(() {
              _list = list;
              _error = null;
            }),
          ),
          SizedBox(height: spacing.lg),
        ],
        if (_list) ..._listFields(l10n) else ..._ruleFields(l10n, flows: flows),
        if (flows) ..._flowFields(l10n),
        SizedBox(height: spacing.lg),
        RuleDirectionField(
          direction: _direction,
          onChanged: (direction) => setState(() => _direction = direction),
        ),
        if (widget.groups.isNotEmpty) ...[
          SizedBox(height: spacing.lg),
          AppSection(
            label: l10n.ruleGroup,
            child: AppChoiceList<String?>(
              flush: true,
              choices: [
                AppChoice<String?>(value: null, title: l10n.ruleGroupNone),
                for (final group in widget.groups)
                  AppChoice<String?>(
                    value: group.id,
                    title: group.name,
                    titlePrivacy: PrivacyCategory.rules,
                    leading: CategoryIcon(icon: group.icon),
                  ),
              ],
              value: _group,
              onChanged: (group) => setState(() => _group = group),
            ),
          ),
        ],
        SizedBox(height: spacing.xl),
        AppButton(label: l10n.commonAdd, expand: true, onPressed: _submit),
      ],
    );
  }

  List<Widget> _ruleFields(AppLocalizations l10n, {required bool flows}) {
    final spacing = context.spacing;
    return [
      AppSection(
        label: l10n.ruleKind,
        child: AppChoiceList<RuleKind>(
          flush: true,
          choices: [
            for (final kind in _offeredKinds)
              AppChoice(
                value: kind,
                title: ruleKindLabel(kind, l10n),
                caption: ruleKindHint(kind, l10n),
              ),
          ],
          value: _kind,
          onChanged: (kind) => setState(() {
            _kind = kind;
            _error = null;
          }),
        ),
      ),
      SizedBox(height: spacing.lg),
      if (_kind == RuleKind.geoip && widget.sets.countries.isNotEmpty) ...[
        AppSection(
          label: l10n.ruleValue,
          child: AppChoiceList<String>(
            flush: true,
            choices: [
              for (final code in widget.sets.countries)
                AppChoice(value: code, title: code.toUpperCase()),
            ],
            value: widget.sets.countries.contains(_value.text)
                ? _value.text
                : widget.sets.countries.first,
            onChanged: (code) => setState(() {
              _value.text = code;
              _error = null;
            }),
          ),
        ),
      ] else if (flows)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 3, child: _valueField(l10n)),
            SizedBox(width: spacing.sm),
            Expanded(flex: 2, child: _portsField(l10n)),
          ],
        )
      else
        _valueField(l10n),
      if (_kind == RuleKind.regex) ...[
        SizedBox(height: spacing.md),
        AppTextField(
          controller: _sample,
          privacy: PrivacyCategory.rules,
          header: l10n.ruleRegexTry,
          hint: l10n.ruleRegexTryHint,
          monospace: true,
          onChanged: (_) => setState(() {}),
        ),
        if (_sampleMatches() case final bool matches)
          Padding(
            padding: EdgeInsets.only(top: spacing.xs),
            child: Text(
              matches ? l10n.ruleRegexMatches : l10n.ruleRegexMisses,
              style: context.typography.label.copyWith(
                color: matches
                    ? context.colors.accentText
                    : context.colors.textMuted,
              ),
            ),
          ),
      ],
    ];
  }

  AppTextField _valueField(AppLocalizations l10n) => AppTextField(
    controller: _value,
    privacy: PrivacyCategory.rules,
    header: l10n.ruleValue,
    hint: ruleKindExample(_kind, l10n),
    errorText: _error ?? _typingError(l10n),
    helper: _valueHelper(l10n),
    monospace: true,
    autofocus: true,
    onChanged: (_) => setState(() => _error = null),
  );

  AppTextField _portsField(AppLocalizations l10n) => AppTextField(
    controller: _ports,
    header: l10n.ruleFlowPort,
    hint: l10n.ruleFlowAny,
    errorText: _portsError,
    helper: _network == _Network.quic ? l10n.ruleFlowQuicNote : null,
    monospace: true,
    enabled: _network != _Network.quic,
    onChanged: (_) => setState(() => _portsError = null),
  );

  /// The port beside the value, or under a country picked from a list.
  List<Widget> _flowFields(AppLocalizations l10n) {
    final spacing = context.spacing;
    final picksCountry =
        _kind == RuleKind.geoip && widget.sets.countries.isNotEmpty;
    final idle = _idleReason(l10n);
    return [
      if (picksCountry) ...[SizedBox(height: spacing.md), _portsField(l10n)],
      SizedBox(height: spacing.md),
      AppSegmented<_Network>(
        segments: [
          AppSegment(value: _Network.any, label: l10n.ruleFlowAny),
          const AppSegment(value: _Network.tcp, label: 'TCP'),
          const AppSegment(value: _Network.udp, label: 'UDP'),
          const AppSegment(value: _Network.quic, label: 'QUIC'),
        ],
        value: _network,
        onChanged: (network) => setState(() {
          if (network == _Network.quic) {
            _ports.text = _quicPort;
          } else if (_network == _Network.quic) {
            _ports.clear();
          }
          _network = network;
          _portsError = null;
        }),
      ),
      if (idle != null) ...[
        SizedBox(height: spacing.md),
        AppBanner(
          kind: AppMessageKind.warning,
          title: l10n.ruleFlowIdleTitle,
          message: idle,
        ),
      ] else if (_outreachesBypass()) ...[
        SizedBox(height: spacing.md),
        AppBanner(
          kind: AppMessageKind.warning,
          message: l10n.ruleFlowWidePorts,
        ),
      ],
    ];
  }

  /// Only the desktop captures by port, the router of Android sees every flow.
  bool _outreachesBypass() {
    if (_direction != RuleDirection.bypassDpi ||
        !ref.watch(onDesktopHostProvider)) {
      return false;
    }
    final flow = _flow();
    return flow != null && dpiEngineSkipsPortsOf(flow);
  }

  /// Null when nothing narrows the rule or the ports do not read yet.
  FlowCondition? _flow() {
    final ports = parseRulePorts(_ports.text);
    if (!ports.isValid) return null;
    return FlowCondition.of(
      network: switch (_network) {
        _Network.any => null,
        _Network.tcp => RuleNetwork.tcp,
        _Network.udp || _Network.quic => RuleNetwork.udp,
      },
      ports: ports.ranges,
    );
  }

  /// Said before the rule is added, from the server the next session takes.
  String? _idleReason(AppLocalizations l10n) {
    final flow = _flow();
    if (flow == null) return null;
    final protocol = ref.watch(activeProtocolProvider);
    if (protocol == null) return null;
    final onDesktop = ref.watch(onDesktopHostProvider);
    final routesNames = ref.watch(nameRoutingProvider);
    bool actsAs(RuleDirection direction) => flowConditionActs(
      TrafficRule(kind: _kind, value: '', direction: direction, flow: flow),
      protocol: protocol,
      onDesktop: onDesktop,
      routesNames: routesNames,
    );
    if (actsAs(_direction)) return null;
    return actsAs(RuleDirection.block)
        ? l10n.ruleFlowOnlyBlock
        : l10n.ruleFlowNotHere;
  }

  /// Read as a pasted list is: a zone, an address, a network or a name, told
  /// apart by the text. What is read is said before it is added.
  List<Widget> _listFields(AppLocalizations l10n) {
    final spacing = context.spacing;
    final read = _readList();
    return [
      AppTextField(
        controller: _value,
        privacy: PrivacyCategory.rules,
        header: l10n.ruleValue,
        hint: l10n.ruleManyHint,
        errorText: _error,
        monospace: true,
        autofocus: true,
        maxLines: 8,
        onChanged: (_) => setState(() => _error = null),
      ),
      if (_value.text.trim().isNotEmpty) ...[
        SizedBox(height: spacing.xs),
        Text(
          [
            l10n.ruleManyRead(read.rules.length),
            if (read.skipped > 0) l10n.ruleManySkipped(read.skipped),
          ].join(' · '),
          style: context.typography.label.copyWith(
            color: read.skipped > 0
                ? context.colors.warning
                : context.colors.textMuted,
          ),
        ),
      ],
    ];
  }

  SiteListImport _readList() =>
      switch (decodeSiteLines(_value.text, direction: _direction)) {
        Success(:final value) => value,
        Failure() => (rules: const <TrafficRule>[], skipped: 0),
      };

  /// An address with host bits names its network, as `VpnService.Builder`
  /// requires. Withheld while addresses are covered.
  String? _valueHelper(AppLocalizations l10n) {
    if (_kind == RuleKind.regex) return l10n.ruleRegexScope;
    if (_kind != RuleKind.ip) return null;
    if (ref.watch(privacyHidesProvider(PrivacyCategory.rules))) return null;
    final typed = _value.text.trim();
    final network = normalizeCidr(typed);
    if (network == null || network == typed) return null;
    return l10n.ruleAddressNetwork(network);
  }

  /// Only a pattern: a half-typed address or name is normal to look at.
  String? _typingError(AppLocalizations l10n) {
    if (_kind != RuleKind.regex) return null;
    final problem = regexProblemWhileTyping(_value.text);
    return problem == null ? null : regexProblemLabel(problem, l10n);
  }

  /// Null while either is missing. The name is canonicalised as one from the
  /// wire is, so the answer matches the service and the classifier.
  bool? _sampleMatches() {
    final sample = normalizeRuleValue(RuleKind.domain, _sample.text);
    if (sample == null) return null;
    final rule = parseRule(
      kind: RuleKind.regex,
      value: _value.text,
      direction: _direction,
    );
    return rule == null ? null : ruleMatchesName(rule, sample);
  }

  /// Without the tables a country or category names nothing, so those kinds are
  /// left out.
  List<RuleKind> get _offeredKinds {
    final missing = ref.watch(geoTablesMissingProvider);
    return <RuleKind>[
      for (final kind in RuleKind.values)
        if (kind.typedByHand &&
            (!missing || (kind != RuleKind.geoip && kind != RuleKind.geosite)))
          kind,
    ];
  }

  /// Answered only when the lists were read.
  bool _unknownSet(TrafficRule rule) =>
      widget.sets.names(rule.kind, rule.value) == false;

  void _submit() {
    final l10n = AppLocalizations.of(context);
    if (_list) {
      final rules = [
        for (final rule in _readList().rules) rule.copyWith(groupId: _group),
      ];
      if (rules.isEmpty) {
        setState(() => _error = l10n.ruleValueInvalid);
        return;
      }
      Navigator.of(context).pop(rules);
      return;
    }
    final flows = _flowShownWith(
      enabled: ref.read(ruleFlowConditionsControllerProvider),
    );
    final ports = parseRulePorts(_ports.text);
    final portsProblem = ports.problem;
    if (flows && portsProblem != null) {
      setState(
        () =>
            _portsError = portListProblemText(portsProblem, ports.detail, l10n),
      );
      return;
    }
    final rule = parseRule(
      kind: _kind,
      value: _value.text,
      direction: _direction,
      groupId: _group,
      flow: flows ? _flow() : null,
    );
    if (rule == null) {
      final problem = _kind == RuleKind.regex
          ? regexProblem(_value.text)
          : null;
      setState(
        () => _error = problem == null
            ? l10n.ruleValueInvalid
            : regexProblemLabel(problem, l10n),
      );
      return;
    }
    if (_unknownSet(rule)) {
      setState(() => _error = l10n.ruleSetUnknown);
      return;
    }
    Navigator.of(context).pop([rule]);
  }
}

/// QUIC is offered as the port it runs on, see [FlowCondition.isQuic].
enum _Network { any, tcp, udp, quic }

const String _quicPort = '443';
