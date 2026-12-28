import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/diagnostics/network_check.dart';
import '../../data/traffic/route_explainer.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/ago_label.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_step_row.dart';
import '../../shared/widgets/app_text_field.dart';
import '../home/failure_look_sheet.dart';
import '../traffic/rule_labels.dart';
import 'network_check_providers.dart';
import 'route_labels.dart';

class NetworkCheckScreen extends ConsumerStatefulWidget {
  const NetworkCheckScreen({super.key});

  @override
  ConsumerState<NetworkCheckScreen> createState() => _NetworkCheckScreenState();
}

class _NetworkCheckScreenState extends ConsumerState<NetworkCheckScreen> {
  final TextEditingController _field = TextEditingController();
  bool _invalid = false;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final check = ref.watch(networkCheckControllerProvider);
    final running = check?.complete == false;

    return AppScreen(
      title: l10n.screenNetworkCheck,
      wide: true,
      child: AppSectionColumns(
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
                      header: l10n.networkCheckField,
                      hint: l10n.routeCheckHint,
                      errorText: _invalid ? l10n.routeCheckInvalid : null,
                      privacy: PrivacyCategory.rules,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.done,
                      onChanged: (_) {
                        if (_invalid) setState(() => _invalid = false);
                      },
                      onSubmitted: (_) {
                        if (!running) _run();
                      },
                    ),
                    SizedBox(height: spacing.md),
                    AppButton(
                      label: l10n.networkCheckRun,
                      icon: AppIcons.connection,
                      expand: true,
                      loading: running,
                      onPressed: running ? null : _run,
                    ),
                  ],
                ),
              ),
              const FailureLookButton(),
              SizedBox(height: spacing.sm),
              AppHint(
                title: l10n.networkCheckIntroTitle,
                text: l10n.networkCheckIntro,
              ),
            ],
          ),
          if (check != null)
            AppSection(
              label: l10n.networkCheckSteps,
              action: AppButton(
                label: l10n.networkCheckCopy,
                icon: AppIcons.copy,
                variant: AppButtonVariant.text,
                onPressed: check.complete
                    ? () => unawaited(copyText(ref, l10n, check.text))
                    : null,
              ),
              child: _Steps(check),
            ),
        ],
      ),
    );
  }

  void _run() {
    final typed = _field.text.trim();
    final target = typed.isEmpty ? null : routeTargetOf(typed);
    if (typed.isNotEmpty && target == null) {
      setState(() => _invalid = true);
      return;
    }
    setState(() => _invalid = false);
    unawaited(ref.read(networkCheckControllerProvider.notifier).run(target));
  }
}

class _Steps extends StatelessWidget {
  const _Steps(this.check);

  final NetworkCheck check;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final server = check.server;
    final exit = check.exit;
    final names = check.names;
    final amneziaDns = check.amneziaDns;
    final udp = check.udp;
    final proxy = check.proxy;
    final killSwitch = check.killSwitch;
    final route = check.route;
    final webRtc = check.webRtc;
    final running = [AppStepLine(l10n.networkCheckRunning)];
    final noSession = [AppStepLine(l10n.networkCheckNoSession)];

    final steps = [
      AppStepRow(
        title: l10n.networkCheckStepServer,
        tone: _toneOf(server?.verdict),
        lines: server == null ? running : _server(server, l10n, noSession),
      ),
      AppStepRow(
        title: l10n.networkCheckStepExit,
        tone: _toneOf(exit?.verdict),
        lines: exit == null ? running : [AppStepLine(_exit(exit, l10n))],
      ),
      AppStepRow(
        title: l10n.networkCheckStepNames,
        tone: _toneOf(names?.verdict),
        lines: names == null ? running : [AppStepLine(_names(names, l10n))],
      ),
      if (amneziaDns?.outcome != AmneziaDnsOutcome.notUsed)
        AppStepRow(
          title: l10n.serviceAmneziaDns,
          tone: _toneOf(check.amneziaDnsVerdict),
          lines: amneziaDns == null ? running : _amneziaDns(check, l10n),
        ),
      if (udp != UdpCheck.notUsed)
        AppStepRow(
          title: l10n.networkCheckStepUdp,
          tone: _toneOf(udp?.verdict),
          lines: udp == null ? running : [AppStepLine(_udp(udp, l10n))],
        ),
      if (proxy != ProxyCheck.unsupported)
        AppStepRow(
          title: l10n.networkCheckStepProxy,
          tone: _toneOf(proxy?.verdict),
          lines: proxy == null ? running : [AppStepLine(_proxy(proxy, l10n))],
        ),
      if (killSwitch != KillSwitchCheck.unsupported)
        AppStepRow(
          title: l10n.screenKillSwitch,
          tone: _toneOf(killSwitch?.verdict),
          lines: killSwitch == null
              ? running
              : [AppStepLine(_killSwitch(killSwitch, l10n))],
        ),
      AppStepRow(
        title: l10n.networkCheckStepWebRtc,
        tone: _toneOf(webRtc?.verdict),
        lines: webRtc == null ? running : [AppStepLine(_webRtc(webRtc, l10n))],
      ),
      AppStepRow(
        title: l10n.networkCheckStepLists,
        tone: _toneOf(check.listsVerdict),
        lines: _lists(check, l10n),
      ),
      AppStepRow(
        title: l10n.networkCheckStepRoute,
        tone: _toneOf(route?.verdict),
        lines: route == null ? running : _route(route, l10n, noSession),
      ),
    ];

    return AppCard(
      padding: EdgeInsets.symmetric(vertical: spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: steps,
      ),
    );
  }

  List<AppStepLine> _server(
    ServerCheck server,
    AppLocalizations l10n,
    List<AppStepLine> noSession,
  ) {
    final age = check.handshakeAge;
    final handshake = age == null
        ? null
        : AppStepLine(l10n.networkCheckLastHandshake(agoLabel(l10n, age)));
    return switch (server) {
      ServerCheck.noSession => noSession,
      ServerCheck.answering => [
        AppStepLine(l10n.networkCheckServerAnswering),
        ?handshake,
      ],
      ServerCheck.stale => [
        AppStepLine(l10n.networkCheckServerStale),
        ?handshake,
      ],
      ServerCheck.silent => [AppStepLine(l10n.networkCheckServerSilent)],
    };
  }

  static String _exit(ExitCheck exit, AppLocalizations l10n) => switch (exit) {
    ExitCheck.noSession => l10n.networkCheckNoSession,
    ExitCheck.proxyMode => l10n.networkCheckExitProxy,
    ExitCheck.noServer => l10n.networkCheckExitNoServer,
    ExitCheck.notAsked => l10n.networkCheckNotAsked,
    ExitCheck.noAccess => l10n.networkCheckExitNoAccess,
    ExitCheck.behindBastion => l10n.networkCheckExitBastion,
    ExitCheck.throughServer => l10n.networkCheckExitThrough,
    ExitCheck.pastTunnel => l10n.networkCheckExitPast,
    ExitCheck.pastByPolicy => l10n.networkCheckExitByPolicy,
    ExitCheck.unanswered => l10n.networkCheckExitUnanswered,
  };

  static String _names(NamesCheck names, AppLocalizations l10n) =>
      switch (names) {
        NamesCheck.noSession => l10n.networkCheckNoSession,
        NamesCheck.notAsked => l10n.networkCheckNotAsked,
        NamesCheck.resolve => l10n.networkCheckNamesResolve,
        NamesCheck.fail => l10n.networkCheckNamesFail,
      };

  static List<AppStepLine> _amneziaDns(
    NetworkCheck check,
    AppLocalizations l10n,
  ) {
    final amneziaDns = check.amneziaDns;
    if (amneziaDns == null) return const [];
    final elapsed = amneziaDns.elapsed;
    return [
      AppStepLine(switch (amneziaDns.outcome) {
        AmneziaDnsOutcome.notUsed ||
        AmneziaDnsOutcome.notAsked => l10n.networkCheckNotAsked,
        AmneziaDnsOutcome.resolves => l10n.networkCheckNamesResolve,
        AmneziaDnsOutcome.upstreamFailing =>
          l10n.networkCheckAmneziaDnsUpstreamFailing,
        AmneziaDnsOutcome.failing => l10n.networkCheckNamesFail,
        AmneziaDnsOutcome.silent => l10n.dnsAmneziaSilent,
      }),
      if (elapsed != null)
        AppStepLine(l10n.dnsMeasureMs(elapsed.inMilliseconds)),
      if (check.systemResolves)
        AppStepLine(l10n.networkCheckAmneziaDnsSystemResolves),
    ];
  }

  static String _udp(UdpCheck udp, AppLocalizations l10n) => switch (udp) {
    UdpCheck.notUsed || UdpCheck.notAsked => l10n.networkCheckNotAsked,
    UdpCheck.carried => l10n.networkCheckUdpCarried,
    UdpCheck.dropped => l10n.networkCheckUdpDropped,
    UdpCheck.unanswered => l10n.networkCheckUdpUnanswered,
  };

  static String _webRtc(WebRtcCheck webRtc, AppLocalizations l10n) =>
      switch (webRtc) {
        WebRtcCheck.noSession => l10n.networkCheckNoSession,
        WebRtcCheck.proxyMode => l10n.networkCheckWebRtcProxy,
        WebRtcCheck.defaultPast => l10n.networkCheckWebRtcDefaultPast,
        WebRtcCheck.ipv6Past => l10n.networkCheckWebRtcIpv6,
        WebRtcCheck.ipv6Unknown => l10n.networkCheckWebRtcIpv6Unknown,
        WebRtcCheck.pastByRules => l10n.networkCheckWebRtcRules,
        WebRtcCheck.kept => l10n.networkCheckWebRtcKept,
        WebRtcCheck.inTunnel => l10n.networkCheckWebRtcInTunnel,
      };

  static String _proxy(ProxyCheck proxy, AppLocalizations l10n) =>
      switch (proxy) {
        ProxyCheck.unsupported => l10n.networkCheckNotAsked,
        ProxyCheck.none => l10n.networkCheckProxyNone,
        ProxyCheck.own => l10n.networkCheckProxyOwn,
        ProxyCheck.inUse => l10n.networkCheckProxyInUse,
        ProxyCheck.dead => l10n.networkCheckProxyDead,
      };

  static String _killSwitch(
    KillSwitchCheck killSwitch,
    AppLocalizations l10n,
  ) => switch (killSwitch) {
    KillSwitchCheck.unsupported ||
    KillSwitchCheck.notAsked => l10n.networkCheckNotAsked,
    KillSwitchCheck.off => l10n.networkCheckKillSwitchOff,
    KillSwitchCheck.noSession => l10n.networkCheckNoSession,
    KillSwitchCheck.proxyMode => l10n.networkCheckExitProxy,
    KillSwitchCheck.holds => l10n.networkCheckKillSwitchHolds,
    KillSwitchCheck.leaks => l10n.networkCheckKillSwitchLeaks,
    KillSwitchCheck.unanswered => l10n.networkCheckKillSwitchUnanswered,
  };

  /// Only the lists that need looking at: a fresh one says nothing the count
  /// has not.
  static List<AppStepLine> _lists(NetworkCheck check, AppLocalizations l10n) {
    final lists = check.lists;
    if (lists.isEmpty) return [AppStepLine(l10n.networkCheckListsNone)];
    final fresh = lists.where((list) => list.verdict == CheckVerdict.passed);
    return [
      AppStepLine(l10n.networkCheckListsFresh(fresh.length, lists.length)),
      for (final list in lists)
        if (list.verdict != CheckVerdict.passed)
          AppStepLine('${list.name}: ${_listProblem(list, l10n)}'),
    ];
  }

  static String _listProblem(RuleListCheck list, AppLocalizations l10n) {
    final source = list.source;
    final failure = source.failure;
    return [
      if (source.updatedAt == null) l10n.splitSourceNever,
      if (failure != null) sourceFailureLabel(failure, l10n),
      if (list.stale && source.updatedAt != null) l10n.networkCheckListDue,
    ].join(' · ');
  }

  /// The ways the name goes, and under the rules' cover what sent it each way.
  static List<AppStepLine> _answered(
    RouteReport report,
    AppLocalizations l10n,
  ) {
    final groups = groupedRouteFindings(report.findings);
    String direction(RouteFinding finding) =>
        routeDirectionLabel(finding.verdict.direction, l10n);
    return [
      AppStepLine(
        {for (final group in groups) direction(group.finding)}.join(' · '),
      ),
      for (final group in groups)
        AppStepLine(
          groups.length > 1
              ? '${direction(group.finding)} · '
                    '${routeReasonLine(group.finding, l10n)}'
              : routeReasonLine(group.finding, l10n),
          privacy: PrivacyCategory.rules,
        ),
    ];
  }

  static List<AppStepLine> _route(
    RouteCheck route,
    AppLocalizations l10n,
    List<AppStepLine> noSession,
  ) => switch (route) {
    RouteNotAsked() => [AppStepLine(l10n.networkCheckRouteNotAsked)],
    RouteNoSession() => noSession,
    RouteFailed() => [AppStepLine(l10n.routeCheckFailed)],
    RouteAnswered(:final report) when report.explanation == null => [
      AppStepLine(l10n.routeCheckNoEngine),
    ],
    RouteAnswered(:final report) when report.unresolved => [
      AppStepLine(l10n.routeCheckUnresolved),
    ],
    RouteAnswered(:final report) => _answered(report, l10n),
  };
}

/// Neutral also while the step is still under way.
AppStatusTone _toneOf(CheckVerdict? verdict) => switch (verdict) {
  CheckVerdict.passed => AppStatusTone.good,
  CheckVerdict.warning => AppStatusTone.warning,
  CheckVerdict.failed => AppStatusTone.danger,
  CheckVerdict.skipped || null => AppStatusTone.neutral,
};
