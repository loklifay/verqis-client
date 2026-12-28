import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/connection/connection_variant.dart';
import '../../domain/connection/failure_layers.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_step_row.dart';
import '../../shared/widgets/message_kind.dart';
import '../servers/server_labels.dart';
import '../servers/server_switch.dart';
import '../servers/servers_providers.dart';
import '../setup/setup_providers.dart';
import 'connection_fallback_providers.dart';
import 'failure_look_providers.dart';

/// Opens the sheet and has it look at the server afresh. Silent where there is
/// nothing to look at.
class FailureLookButton extends ConsumerWidget {
  const FailureLookButton({this.variant = AppButtonVariant.text, super.key});

  final AppButtonVariant variant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = ref.watch(failureLookTargetProvider);
    if (target == null) return const SizedBox.shrink();
    return AppButton(
      label: AppLocalizations.of(context).failureLookAsk,
      icon: AppIcons.search,
      variant: variant,
      onPressed: () => unawaited(_open(context, ref, target)),
    );
  }
}

Future<void> _open(
  BuildContext context,
  WidgetRef ref,
  ConnectionVariant target,
) {
  unawaited(ref.read(failureLookControllerProvider.notifier).run(target));
  return showAppSheet<void>(
    context: context,
    title: AppLocalizations.of(context).failureLookTitle,
    icon: AppIcons.search,
    builder: (_) => _FailureLookView(target),
  );
}

class _FailureLookView extends ConsumerWidget {
  const _FailureLookView(this.target);

  final ConnectionVariant target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(failureLookControllerProvider);
    final server = ref.watch(
      serversControllerProvider.select(
        (state) => state.value?.servers
            .where((server) => server.id == target.serverId)
            .firstOrNull,
      ),
    );
    if (report == null || report.variant != target || server == null) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final layers = report.layers;
    final cause = layers.cause;
    final entrance = _entranceOf(server, l10n);
    final advice = cause == null
        ? null
        : failureAdviceFor(
            cause,
            server: server,
            containerName: target.containerName,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (cause == null)
          AppBanner(
            kind: AppMessageKind.info,
            title: entrance,
            message: l10n.networkCheckRunning,
          )
        else
          AppBanner(
            kind: switch (cause) {
              FailureCause.none => AppMessageKind.success,
              FailureCause.undetermined ||
              FailureCause.unasked => AppMessageKind.info,
              _ => AppMessageKind.warning,
            },
            title: _title(cause, l10n, entrance: entrance, port: layers.port),
            message: _text(cause, l10n),
          ),
        SizedBox(height: spacing.md),
        AppCard(
          padding: EdgeInsets.symmetric(vertical: spacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _steps(layers, l10n),
          ),
        ),
        SizedBox(height: spacing.md),
        if (advice != null)
          AppButton(
            label: switch (advice) {
              ConnectAgain() => l10n.homeConnect,
              OpenXraySettings() => l10n.failureLookActionXray,
              SwitchProtocol(:final container) => l10n.failureLookActionSwitch(
                protocolLabel(container, l10n),
              ),
              AddSecondEntrance() => l10n.serverAddSecondEntrance,
              OpenServer() => l10n.failureLookActionServer,
            },
            expand: true,
            onPressed: () => unawaited(_follow(context, ref, advice, server)),
          ),
        AppButton(
          label: l10n.failureLookAgain,
          icon: AppIcons.refresh,
          variant: AppButtonVariant.text,
          expand: true,
          onPressed: cause == null
              ? null
              : () => unawaited(
                  ref.read(failureLookControllerProvider.notifier).run(target),
                ),
        ),
      ],
    );
  }

  String _entranceOf(Server server, AppLocalizations l10n) {
    final container = server.tunnelContainerNamed(target.containerName);
    return [
      if (container == null)
        protocolLabel(container, l10n)
      else
        entranceLabel(server, container, l10n),
      if (target.entrance != XrayEntrance.main)
        entranceName(target.entrance, l10n),
    ].join(' · ');
  }

  Future<void> _follow(
    BuildContext context,
    WidgetRef ref,
    FailureAdvice advice,
    Server server,
  ) async {
    final router = GoRouter.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final l10n = AppLocalizations.of(context);
    final connection = ref.read(connectionFallbackControllerProvider.notifier);
    final setup = ref.read(setupControllerProvider.notifier);
    Navigator.of(context).pop();
    switch (advice) {
      case ConnectAgain():
        await connection.connect();
      case OpenXraySettings():
        await router.push(
          '${AppRoutes.protocolXray}?id=${server.id}'
          '&container=${target.containerName}',
        );
      case SwitchProtocol(container: final other):
        await switchProtocolIn(container, l10n, server.id, other.containerName);
        await connection.connect();
      case AddSecondEntrance():
        await setup.startSecondEntrance(server);
        await router.push(AppRoutes.setupProtocolSettings);
      case OpenServer():
        await router.push('${AppRoutes.serverDetails}?id=${server.id}');
    }
  }
}

/// A step the look never came to is left out once it is over.
List<Widget> _steps(FailureLayers layers, AppLocalizations l10n) {
  AppStepRow? step(String title, (String, AppStatusTone)? answer) {
    if (answer == null && layers.complete) return null;
    final (text, tone) =
        answer ?? (l10n.networkCheckRunning, AppStatusTone.neutral);
    return AppStepRow(
      title: title,
      lines: [AppStepLine(text)],
      tone: tone,
      compact: true,
    );
  }

  final port = layers.port;
  final overTcp = layers.opening != EntranceOpening.silent;
  final greeting = layers.greeting;
  return [
    if (layers.named) ?step(l10n.failureLookStepName, _name(layers.name, l10n)),
    if (overTcp && port != null)
      ?step(l10n.failureLookStepPort(port), _door(layers.door, l10n)),
    if (layers.opening.greets)
      ?step(l10n.xraySecurity, _greeting(greeting?.own, l10n)),
    for (final (title, answer) in [
      (l10n.failureLookStepOtherName, greeting?.other),
      (l10n.failureLookStepKeyless, greeting?.keyless),
    ])
      if (answer != null)
        ?step(title, (
          answer.isHeard ? l10n.hostStatusStageUp : l10n.serviceReachUnanswered,
          answer.isHeard ? AppStatusTone.good : AppStatusTone.danger,
        )),
    ?step(
      layers.asksHandshake ? l10n.xraySecurity : l10n.failureLookStepThrough,
      _through(layers, l10n),
    ),
    if (port != null)
      ?step(l10n.failureLookStepMachine, switch (layers.machine) {
        null => null,
        final door when door.isThere => (
          l10n.hostStatusStageUp,
          AppStatusTone.good,
        ),
        _ => (
          l10n.serviceReachUnanswered,
          layers.machineKnown ? AppStatusTone.danger : AppStatusTone.neutral,
        ),
      }),
  ];
}

(String, AppStatusTone)? _name(ServerNameAnswer? name, AppLocalizations l10n) =>
    switch (name) {
      null => null,
      ServerNameAnswer.found => (l10n.failureLookNameFound, AppStatusTone.good),
      ServerNameAnswer.missing => (
        l10n.failureLookNameMissing,
        AppStatusTone.danger,
      ),
      ServerNameAnswer.misled => (
        l10n.failureLookNameMisled,
        AppStatusTone.danger,
      ),
    };

(String, AppStatusTone)? _door(ServerDoor? door, AppLocalizations l10n) =>
    switch (door) {
      null => null,
      ServerDoor.open => (l10n.failureLookPortOpen, AppStatusTone.good),
      ServerDoor.refused => (l10n.failureLookPortClosed, AppStatusTone.danger),
      ServerDoor.silent => (l10n.serviceReachUnanswered, AppStatusTone.danger),
    };

(String, AppStatusTone)? _greeting(
  GreetingAnswer? own,
  AppLocalizations l10n,
) => switch (own) {
  null => null,
  GreetingAnswer.accepted => (l10n.failureLookGreetingDone, AppStatusTone.good),
  GreetingAnswer.stranger => (
    l10n.failureLookGreetingStranger,
    AppStatusTone.danger,
  ),
  GreetingAnswer.refused => (
    l10n.failureLookGreetingRefused,
    AppStatusTone.danger,
  ),
  GreetingAnswer.broken ||
  GreetingAnswer.cut => (l10n.failureLookGreetingCut, AppStatusTone.danger),
  GreetingAnswer.silent => (l10n.serviceReachUnanswered, AppStatusTone.danger),
};

(String, AppStatusTone)? _through(
  FailureLayers layers,
  AppLocalizations l10n,
) => switch (layers.through) {
  null || ThroughAnswer.unasked => null,
  ThroughAnswer.answered => (
    layers.asksHandshake
        ? l10n.failureLookGreetingDone
        : l10n.failureLookThroughOpens,
    AppStatusTone.good,
  ),
  ThroughAnswer.silent => (
    layers.asksHandshake
        ? l10n.serviceReachUnanswered
        : l10n.failureLookThroughFails,
    AppStatusTone.danger,
  ),
  ThroughAnswer.frozen => (l10n.failureLookThroughFrozen, AppStatusTone.danger),
};

String _title(
  FailureCause cause,
  AppLocalizations l10n, {
  required String entrance,
  required int? port,
}) => switch (cause) {
  FailureCause.none => l10n.failureLookNoneTitle,
  FailureCause.nameMissing => l10n.failureLookNameMissingTitle,
  FailureCause.nameMisled => l10n.failureLookNameMisledTitle,
  FailureCause.serverSilent => l10n.failureLookServerSilentTitle,
  FailureCause.portClosed => l10n.failureLookPortClosedTitle(port ?? 0),
  FailureCause.portBlocked => l10n.failureLookPortBlockedTitle(port ?? 0),
  FailureCause.siteNameCut => l10n.failureLookSiteNameCutTitle,
  FailureCause.siteUnfit => l10n.failureLookSiteUnfitTitle,
  FailureCause.handshakeCut => l10n.failureLookHandshakeCutTitle,
  FailureCause.keyRefused => l10n.failureLookKeyRefusedTitle,
  FailureCause.foreignServer => l10n.failureLookForeignServerTitle,
  FailureCause.nothingThrough => l10n.failureLookNothingThroughTitle,
  FailureCause.frozen => l10n.failureLookFrozenTitle,
  FailureCause.entranceSilent => l10n.failureLookEntranceSilentTitle(entrance),
  FailureCause.undetermined => l10n.failureLookUndeterminedTitle,
  FailureCause.unasked => l10n.failureLookUnaskedTitle,
};

String _text(FailureCause cause, AppLocalizations l10n) => switch (cause) {
  FailureCause.none => l10n.failureLookNoneText,
  FailureCause.nameMissing => l10n.failureLookNameMissingText,
  FailureCause.nameMisled => l10n.failureLookNameMisledText,
  FailureCause.serverSilent => l10n.failureLookServerSilentText,
  FailureCause.portClosed => l10n.failureLookPortClosedText,
  FailureCause.portBlocked => l10n.failureLookPortBlockedText,
  FailureCause.siteNameCut => l10n.failureLookSiteNameCutText,
  FailureCause.siteUnfit => l10n.failureLookSiteUnfitText,
  FailureCause.handshakeCut => l10n.failureLookHandshakeCutText,
  FailureCause.keyRefused => l10n.failureLookKeyRefusedText,
  FailureCause.foreignServer => l10n.failureLookForeignServerText,
  FailureCause.nothingThrough => l10n.failureLookNothingThroughText,
  FailureCause.frozen => l10n.failureLookFrozenText,
  FailureCause.entranceSilent => l10n.failureLookEntranceSilentText,
  FailureCause.undetermined => l10n.failureLookUndeterminedText,
  FailureCause.unasked => l10n.failureLookUnaskedText,
};
