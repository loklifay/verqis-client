import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/traffic/route_explainer.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/resolver_comparison.dart';
import '../../domain/traffic/route_explanation.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../home/connection_providers.dart';
import '../traffic/apps_providers.dart';
import '../traffic/program_picker.dart';
import '../traffic/rule_labels.dart';
import '../traffic/sites_providers.dart';
import '../traffic/traffic_providers.dart';
import 'route_check_providers.dart';
import 'route_labels.dart';

const AppLogger _logger = AppLogger('route');

/// Asked of the engine that decides: an answer computed here would be a fourth
/// way of matching beside the three engines'.
class RouteCheckScreen extends ConsumerStatefulWidget {
  const RouteCheckScreen({super.key, this.target});

  /// A site or address another screen asks about, asked at once while connected.
  final String? target;

  @override
  ConsumerState<RouteCheckScreen> createState() => _RouteCheckScreenState();
}

class _RouteCheckScreenState extends ConsumerState<RouteCheckScreen> {
  final TextEditingController _field = TextEditingController();

  Future<RouteReport>? _answer;

  /// A package on Android, an executable path on the desktop.
  String? _app;

  /// Null for an address: there is no name to ask resolvers about.
  Future<ResolverComparison?>? _comparison;
  bool _asking = false;
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    final target = widget.target;
    if (target == null || target.isEmpty) return;
    _field.text = target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          ref.read(connectionStateControllerProvider) ==
              ConnectionStatus.connected) {
        _ask();
      }
    });
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final connected =
        ref.watch(connectionStateControllerProvider) ==
        ConnectionStatus.connected;

    return AppScreen(
      title: l10n.screenRouteCheck,
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!connected) ...[
            AppBanner(
              kind: AppMessageKind.info,
              message: l10n.routeCheckNoSession,
            ),
            SizedBox(height: spacing.lg),
          ],
          AppSectionColumns(
            blocks: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppTextField(
                          controller: _field,
                          header: l10n.routeCheckField,
                          hint: l10n.routeCheckHint,
                          errorText: _invalid ? l10n.routeCheckInvalid : null,
                          privacy: PrivacyCategory.rules,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.search,
                          onChanged: (_) {
                            if (_invalid) setState(() => _invalid = false);
                          },
                          onSubmitted: (_) {
                            if (connected) _ask();
                          },
                        ),
                        SizedBox(height: spacing.sm),
                        _AppChoice(
                          app: _app,
                          onPick: _pickApp,
                          onClear: () => setState(() => _app = null),
                        ),
                        SizedBox(height: spacing.sm),
                        AppButton(
                          label: l10n.routeCheckAsk,
                          icon: AppIcons.search,
                          expand: true,
                          loading: _asking,
                          onPressed: connected && !_asking ? _ask : null,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: spacing.sm),
                  AppHint(title: l10n.routeCheckIntro),
                ],
              ),
              FutureBuilder<RouteReport>(
                future: _answer,
                builder: (context, snapshot) {
                  if (_answer == null ||
                      snapshot.connectionState == ConnectionState.waiting) {
                    return const SizedBox.shrink();
                  }
                  return switch (snapshot) {
                    AsyncSnapshot(:final RouteReport data) => _Report(data),
                    _ => AppBanner(
                      kind: AppMessageKind.error,
                      message: l10n.routeCheckFailed,
                    ),
                  };
                },
              ),
              FutureBuilder<ResolverComparison?>(
                future: _comparison,
                builder: (context, snapshot) {
                  if (_comparison == null ||
                      snapshot.connectionState == ConnectionState.waiting) {
                    return const SizedBox.shrink();
                  }
                  return _Comparison(snapshot.data);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _pickApp() async {
    final picked = await pickInstalledProgram(
      context: context,
      running: ref.read(onDesktopHostProvider),
    );
    if (picked != null && mounted) setState(() => _app = picked);
  }

  void _ask() {
    if (_asking) return;
    final target = routeTargetOf(_field.text);
    if (target == null) {
      setState(() => _invalid = true);
      return;
    }
    setState(() {
      _invalid = false;
      _asking = true;
      _answer = _explain(
        target,
        ref.read(effectiveTrafficPolicyProvider),
        _app,
      );
      _comparison = target.name.isEmpty ? null : _compare(target.name);
    });
  }

  Future<ResolverComparison?> _compare(String name) async {
    try {
      return await ref.read(resolverComparerProvider)(name);
    } on AppFailure catch (failure) {
      _logger.failure('The resolvers could not be compared', failure);
      return null;
    }
  }

  Future<RouteReport> _explain(
    RouteTarget target,
    TrafficPolicy policy,
    String? app,
  ) async {
    try {
      return await ref
          .read(routeExplainerProvider)
          .explain(target, policy, app: app);
    } on AppFailure catch (error, stackTrace) {
      _logger.warning('The engine could not be asked', error, stackTrace);
      rethrow;
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }
}

class _Report extends ConsumerWidget {
  const _Report(this.report);

  final RouteReport report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final explanation = report.explanation;
    if (explanation == null) {
      return AppStage(
        title: l10n.routeCheckAnswer,
        status: l10n.routeCheckNoEngine,
        tone: AppStatusTone.warning,
      );
    }

    final app = explanation.app;
    final groups = (app?.verdict.addressMatters ?? true)
        ? groupedRouteFindings(report.findings)
        : const <({RouteFinding finding, List<String> addresses})>[];
    final directions = [
      ...{for (final group in groups) group.finding.verdict.direction},
    ];
    final (status, tone) = switch ((app, directions)) {
      (final AppRoute app?, _) when !app.verdict.addressMatters => (
        _appVerdict(app, l10n),
        app.verdict == AppRouteVerdict.blocked
            ? AppStatusTone.danger
            : AppStatusTone.neutral,
      ),
      (_, [final RouteDirection direction]) => (
        routeDirectionLabel(direction, l10n),
        _directionTone(direction),
      ),
      (_, []) => (_engineName(explanation.engine, l10n), AppStatusTone.neutral),
      _ => (
        [
          for (final direction in directions)
            routeDirectionLabel(direction, l10n),
        ].join(' · '),
        AppStatusTone.neutral,
      ),
    };
    final resolver = _resolverWell(explanation, l10n);
    final circumstances = ref.watch(ruleCircumstancesProvider);
    final uncounted = [
      for (final rule in report.uncounted)
        if (circumstances.unsupported(rule) == null)
          [
            rule.displayValue,
            ?rule.flow?.label,
            ruleDirectionLabel(rule.direction, l10n),
          ].join(' · '),
    ];
    final pausedUntil = app?.pausedUntil;
    final elsewhere = app == null || app.verdict == AppRouteVerdict.blocked
        ? null
        : switch (app.network) {
            AppBlockNetwork.cellular => l10n.routeCheckAppAllowedCellular,
            AppBlockNetwork.wifi => l10n.routeCheckAppAllowedWifi,
            null => null,
          };
    final notes = <AppStatusLine>[
      if (report.appUnanswered)
        AppStatusLine(
          text: l10n.routeCheckAppUnanswered,
          tone: AppStatusTone.warning,
        ),
      if (app != null && app.verdict.addressMatters)
        AppStatusLine(text: _appVerdict(app, l10n)),
      if (app?.folder case final String folder)
        AppStatusLine(
          text: l10n.routeCheckAppFolder(
            PrivateText.textOf(ref, folder, PrivacyCategory.rules),
          ),
        ),
      if (app?.owner case final String owner)
        AppStatusLine(
          text: l10n.routeCheckAppOwner(
            PrivateText.textOf(
              ref,
              _appLabel(ref, owner),
              PrivacyCategory.rules,
            ),
          ),
        ),
      if (app?.leftOut ?? false)
        AppStatusLine(
          text: l10n.routeCheckAppLeftOut,
          tone: AppStatusTone.warning,
        ),
      if (app?.pending ?? false)
        AppStatusLine(
          text: l10n.routeCheckAppPending,
          tone: AppStatusTone.warning,
        ),
      if (elsewhere != null) AppStatusLine(text: elsewhere),
      if (pausedUntil != null)
        AppStatusLine(
          text: l10n.routeCheckAppPaused(
            MaterialLocalizations.of(context)
                .formatTimeOfDay(TimeOfDay.fromDateTime(pausedUntil.toLocal())),
          ),
        ),
      if (explanation.chosenInTunnel && app == null)
        AppStatusLine(
          text: explanation.engine == RouteEngine.xray
              ? l10n.routeCheckChosenCore
              : l10n.routeCheckChosenOthers,
        ),
      if (uncounted.isNotEmpty && groups.isNotEmpty)
        AppStatusLine(
          text: l10n.routeCheckFlowRules(
            PrivateText.textOf(
              ref,
              uncounted.join(', '),
              PrivacyCategory.rules,
            ),
          ),
          tone: AppStatusTone.warning,
        ),
      if (report.unresolved)
        AppStatusLine(
          text: l10n.routeCheckUnresolved,
          tone: AppStatusTone.warning,
        ),
      if (report.pooled) AppStatusLine(text: l10n.routeCheckPooled),
      if (groups.any((group) => group.finding.verdict.learned))
        AppStatusLine(text: l10n.routeCheckLearned),
      if (groups.any((group) => group.finding.verdict.moved))
        AppStatusLine(text: l10n.routeCheckMoved),
      if (groups.any((group) => group.finding.verdict.sharedAddress))
        AppStatusLine(
          text: l10n.routeCheckSharedAddress,
          tone: AppStatusTone.warning,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppStage(
          title: l10n.routeCheckAnswer,
          status: status,
          tone: tone,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final group in groups) ...[
                _FindingWell(
                  finding: group.finding,
                  addresses: group.addresses,
                  named: directions.length > 1,
                ),
                SizedBox(height: spacing.sm),
              ],
              AppEvenRow(
                children: [
                  AppStageWell(
                    icon: _engineIcon(explanation.engine),
                    title: _engineName(explanation.engine, l10n),
                    detail: l10n.routeCheckEngineDetail,
                  ),
                  ?resolver,
                ],
              ),
            ],
          ),
        ),
        for (final note in notes) ...[SizedBox(height: spacing.sm), note],
      ],
    );
  }
}

String _appLabel(WidgetRef ref, String packageName) =>
    ref
        .watch(installedAppsProvider)
        .value
        ?.where((entry) => entry.packageName == packageName)
        .firstOrNull
        ?.label ??
    packageName;

String _appVerdict(AppRoute app, AppLocalizations l10n) =>
    switch (app.verdict) {
      AppRouteVerdict.unjudged => l10n.routeCheckAppUnjudged,
      AppRouteVerdict.blocked => switch ((app.reason, app.network)) {
        (AppBlockReason.newApp, _) => l10n.routeCheckAppBlockedNew,
        (_, AppBlockNetwork.cellular) => l10n.routeCheckAppBlockedCellular,
        (_, AppBlockNetwork.wifi) => l10n.routeCheckAppBlockedWifi,
        _ => l10n.routeCheckAppBlocked,
      },
      AppRouteVerdict.bypass => l10n.routeCheckAppBypass,
      AppRouteVerdict.tunnel => l10n.routeCheckAppTunnel,
      AppRouteVerdict.rules => l10n.routeCheckAppRules,
      AppRouteVerdict.rulesOnly => l10n.routeCheckAppRulesOnly,
      AppRouteVerdict.strict => l10n.routeCheckAppStrict,
    };

AppStatusTone _directionTone(RouteDirection direction) => switch (direction) {
  RouteDirection.tunnel => AppStatusTone.good,
  RouteDirection.block => AppStatusTone.danger,
  RouteDirection.bypass ||
  RouteDirection.bypassDpi ||
  RouteDirection.local => AppStatusTone.neutral,
};

IconData _directionIcon(RouteDirection direction) => switch (direction) {
  RouteDirection.tunnel => AppIcons.security,
  RouteDirection.bypass => AppIcons.splitTunneling,
  RouteDirection.bypassDpi => AppIcons.dpiBypass,
  RouteDirection.block => AppIcons.appBlock,
  RouteDirection.local => AppIcons.devicePhone,
};

/// Answers alike but for the address are one well. Where the addresses part
/// ways, each well names its own way.
class _FindingWell extends StatelessWidget {
  const _FindingWell({
    required this.finding,
    required this.addresses,
    required this.named,
  });

  final RouteFinding finding;
  final List<String> addresses;
  final bool named;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final direction = finding.verdict.direction;
    final detail = [
      if (named) routeDirectionLabel(direction, l10n),
      ...addresses,
    ].join(' · ');
    return AppStageWell(
      icon: _directionIcon(direction),
      tone: _directionTone(direction),
      title: routeReasonLine(finding, l10n),
      titlePrivacy: PrivacyCategory.rules,
      detail: detail.isEmpty ? null : detail,
      detailPrivacy: addresses.isEmpty ? null : PrivacyCategory.addresses,
    );
  }
}

AppStageWell? _resolverWell(
  RouteExplanation explanation,
  AppLocalizations l10n,
) {
  final address = explanation.resolverAddress ?? '';
  final (title, detail, isAddress) = switch (explanation.resolver) {
    ResolverRoute.session => (
      l10n.routeCheckResolverSessionTitle,
      l10n.routeCheckResolverSessionDetail,
      false,
    ),
    ResolverRoute.named => (address, l10n.routeCheckResolverNamedDetail, true),
    ResolverRoute.network => (
      address,
      l10n.routeCheckResolverNetworkDetail,
      true,
    ),
    ResolverRoute.tunnel => (
      l10n.routeCheckResolverTunnelTitle,
      l10n.routeCheckResolverTunnelDetail,
      false,
    ),
    ResolverRoute.record => (
      l10n.routeCheckResolverRecordTitle,
      l10n.routeCheckResolverRecordDetail,
      false,
    ),
    ResolverRoute.none => (
      l10n.routeCheckResolverNoneTitle,
      l10n.routeCheckResolverNoneDetail,
      false,
    ),
    null => (null, null, false),
  };
  if (title == null) return null;
  return AppStageWell(
    icon: AppIcons.dns,
    title: title,
    detail: detail,
    monospace: isAddress,
    titlePrivacy: isAddress ? PrivacyCategory.addresses : null,
  );
}

class _AppChoice extends ConsumerWidget {
  const _AppChoice({
    required this.app,
    required this.onPick,
    required this.onClear,
  });

  final String? app;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final chosen = app;
    final label = chosen == null
        ? l10n.routeCheckAppAny
        : _appLabel(ref, chosen);
    return AppListTile(
      flush: true,
      title: ref.watch(onDesktopHostProvider)
          ? l10n.routeCheckProgram
          : l10n.routeCheckApp,
      subtitle: label,
      subtitlePrivacy: chosen == null ? null : PrivacyCategory.rules,
      icon: AppIcons.application,
      onTap: onPick,
      trailing: chosen == null
          ? null
          : AppIconButton(
              icon: AppIcons.close,
              tooltip: l10n.routeCheckAppClear,
              onPressed: onClear,
            ),
    );
  }
}

class _Comparison extends StatelessWidget {
  const _Comparison(this.comparison);

  /// Null where the session cannot ask both.
  final ResolverComparison? comparison;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final compared = comparison;
    final (verdict, tone) = switch (compared?.verdict) {
      null => (l10n.routeCheckResolversUnavailable, AppStatusTone.neutral),
      ResolverVerdict.same => (
        l10n.routeCheckResolversSame,
        AppStatusTone.good,
      ),
      ResolverVerdict.differentPublic => (
        l10n.routeCheckResolversDifferent,
        AppStatusTone.neutral,
      ),
      ResolverVerdict.networkBlocks => (
        l10n.routeCheckResolversBlocks,
        AppStatusTone.warning,
      ),
      ResolverVerdict.networkSpoofs => (
        l10n.routeCheckResolversSpoofs,
        AppStatusTone.warning,
      ),
      ResolverVerdict.networkSilent => (
        l10n.routeCheckResolversNetworkSilent,
        AppStatusTone.warning,
      ),
      ResolverVerdict.networkFails => (
        l10n.routeCheckResolversFails,
        AppStatusTone.neutral,
      ),
      ResolverVerdict.truncated => (
        l10n.routeCheckResolversTruncated,
        AppStatusTone.neutral,
      ),
      ResolverVerdict.networkUnasked => (
        l10n.routeCheckResolversNetworkUnasked,
        AppStatusTone.neutral,
      ),
      ResolverVerdict.tunnelEmpty => (
        l10n.routeCheckResolversTunnelEmpty,
        AppStatusTone.neutral,
      ),
      ResolverVerdict.tunnelSilent => (
        l10n.routeCheckResolversTunnelSilent,
        AppStatusTone.neutral,
      ),
    };
    final asked = switch (compared?.network.status) {
      ResolverStatus.answered || ResolverStatus.silent => true,
      _ => false,
    };
    return AppSection(
      label: l10n.routeCheckResolvers,
      footnote: asked ? AppHint(title: l10n.routeCheckResolversNote) : null,
      child: AppCard(
        padding: EdgeInsets.symmetric(vertical: spacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (compared != null) ...[
              _ResolverRow(
                title: l10n.routeCheckResolversTunnel,
                side: compared.tunnel,
              ),
              _ResolverRow(
                title: l10n.routeCheckResolversNetwork,
                side: compared.network,
              ),
            ],
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: spacing.lg,
                vertical: spacing.sm,
              ),
              child: AppStatusLine(text: verdict, tone: tone),
            ),
          ],
        ),
      ),
    );
  }
}

/// Who was asked stands at the end, what it answered under the side's name.
class _ResolverRow extends StatelessWidget {
  const _ResolverRow({required this.title, required this.side});

  final String title;
  final ResolverSide side;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final resolver = side.resolver;
    final answer = switch (side) {
      ResolverSide(status: ResolverStatus.none) =>
        l10n.routeCheckAnswerNoResolver,
      ResolverSide(status: ResolverStatus.failed) =>
        l10n.routeCheckAnswerFailed,
      ResolverSide(status: ResolverStatus.silent) =>
        l10n.routeCheckAnswerSilent,
      ResolverSide(rcode: rcodeNameError) => l10n.routeCheckAnswerNoName,
      ResolverSide(:final rcode) when rcode != rcodeSuccess =>
        l10n.routeCheckAnswerRefused(rcode),
      ResolverSide(:final addresses) when addresses.isEmpty =>
        l10n.routeCheckAnswerEmpty,
      _ => null,
    };
    final partial = switch (side.incomplete) {
      (:final family, rcode: null) => l10n.routeCheckAnswerPartialSilent(
        _familyName(family),
      ),
      (:final family, :final int rcode) => l10n.routeCheckAnswerPartialRefused(
        _familyName(family),
        rcode,
      ),
      null => side.truncated ? l10n.routeCheckAnswerTruncated : null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppListTile(
          title: title,
          subtitle: answer ?? side.addresses.join(', '),
          subtitlePrivacy: answer == null ? PrivacyCategory.addresses : null,
          trailing: resolver == null
              ? null
              : PrivateText(
                  resolver,
                  category: PrivacyCategory.addresses,
                  style: context.typography.mono.copyWith(
                    color: context.colors.textMuted,
                  ),
                ),
        ),
        if (partial != null)
          Padding(
            padding: EdgeInsets.fromLTRB(spacing.lg, 0, spacing.lg, spacing.sm),
            child: AppStatusLine(text: partial, tone: AppStatusTone.warning),
          ),
      ],
    );
  }
}

String _familyName(AddressFamily family) => switch (family) {
  AddressFamily.ipv4 => 'IPv4 (A)',
  AddressFamily.ipv6 => 'IPv6 (AAAA)',
};

String _engineName(RouteEngine engine, AppLocalizations l10n) =>
    switch (engine) {
      RouteEngine.classifier => l10n.routeCheckEngineClassifier,
      RouteEngine.xray => l10n.routeCheckEngineXray,
      RouteEngine.service => l10n.routeCheckEngineService,
    };

IconData _engineIcon(RouteEngine engine) => switch (engine) {
  RouteEngine.classifier => AppIcons.devicePhone,
  RouteEngine.xray => AppIcons.protocol,
  RouteEngine.service => AppIcons.service,
};
