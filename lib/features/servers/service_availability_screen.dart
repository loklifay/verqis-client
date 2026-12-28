import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../app/routes.dart';
import '../../core/result.dart';
import '../../data/config/multihop_codec.dart';
import '../../data/geo/country_names.dart';
import '../../data/install/patches/warp_exit_patch.dart';
import '../../data/traffic/service_availability.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/toast_queue.dart';
import '../home/connection_providers.dart';
import '../icons/icon_picker.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/text_measure.dart';
import 'missing_server_screen.dart';
import 'server_labels.dart';
import 'service_availability_providers.dart';
import 'service_mark_providers.dart';
import 'service_mark_view.dart';
import 'servers_providers.dart';

class ServiceAvailabilityScreen extends ConsumerWidget {
  const ServiceAvailabilityScreen({required this.serverId, super.key});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final server = ref
        .watch(serversControllerProvider)
        .value
        ?.servers
        .withId(serverId);
    if (server == null || server.isLocalSession) {
      return MissingServerScreen(
        title: l10n.screenServiceAvailability,
        icon: AppIcons.site,
      );
    }

    if (server.credentials == null) return _ThroughTunnel(server: server);

    final check = ref.watch(serviceAvailabilityProvider(serverId));
    final exits = switch (check) {
      AsyncValue(isLoading: true) => const <ExitAnswers>[],
      AsyncData(value: ServicesAnswered(:final exits)) => exits,
      _ => const <ExitAnswers>[],
    };

    return AppScreen(
      title: l10n.screenServiceAvailability,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _CheckStage(
                server: server,
                check: check,
                onRecheck: () =>
                    ref.invalidate(serviceAvailabilityProvider(serverId)),
              ),
              SizedBox(height: context.spacing.sm),
              AppHint(
                title: l10n.serviceAvailabilityHintTitle,
                text: l10n.serviceAvailabilityMessage,
              ),
            ],
          ),
          for (final exit in exits)
            _Exit(server: server, exit: exit, titled: exits.length > 1),
          if (exits.isNotEmpty) _ToWarp(server: server, exits: exits),
          if (exits.isNotEmpty) _Flag(server: server, exits: exits),
          _Chains(server: server),
        ],
      ),
    );
  }
}

/// For a server with no machine to ask from: this device asks through the
/// tunnel, when pressed and while the session is on this very server.
class _ThroughTunnel extends ConsumerWidget {
  const _ThroughTunnel({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final check = ref.watch(tunnelServiceCheckControllerProvider);
    final mark = ref.watch(
      serviceMarksProvider.select((marks) => marks[server.id]),
    );
    final connected =
        ref.watch(connectionStateControllerProvider) ==
            ConnectionStatus.connected &&
        !ref.watch(sessionMovingControllerProvider) &&
        ref.watch(tunnelCarriesProvider(server.id)) &&
        ref.watch(activeServerProvider)?.id == server.id;
    final answers = mark?.answers ?? const <ServiceAnswer>[];
    final date = DateFormat.yMMMd(Localizations.localeOf(context).toString());
    final (status, tone) = switch (check) {
      _ when !connected && mark == null => (
        l10n.serviceTunnelConnectFirst,
        AppStatusTone.neutral,
      ),
      TunnelServiceCheck(running: true) when connected => (
        l10n.serviceTunnelChecking,
        AppStatusTone.neutral,
      ),
      TunnelServiceCheck(:final refusal?) when connected => (
        _refusalText(refusal, l10n),
        AppStatusTone.warning,
      ),
      _ when mark == null => (l10n.serviceNotCheckedYet, AppStatusTone.neutral),
      _ => (_countOf(l10n, answers), toneOfServices(answers)),
    };

    return AppScreen(
      title: l10n.screenServiceAvailability,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppStage(
                title: l10n.serviceAvailabilityStageTitle,
                status: status,
                tone: tone,
                child: AppButton(
                  label: l10n.serviceTunnelRun,
                  expand: true,
                  loading: connected && check.running,
                  onPressed: connected
                      ? () => unawaited(
                          ref
                              .read(
                                tunnelServiceCheckControllerProvider.notifier,
                              )
                              .run(),
                        )
                      : null,
                ),
              ),
              if (!connected && mark != null) ...[
                SizedBox(height: context.spacing.sm),
                AppHint(title: l10n.serviceTunnelConnectFirst),
              ],
              SizedBox(height: context.spacing.sm),
              AppHint(
                title: l10n.serviceTunnelHintTitle,
                text: l10n.serviceTunnelHint,
              ),
            ],
          ),
          if (mark != null)
            AppSection(
              label: l10n.serviceMarkAt(date.format(mark.at.toLocal())),
              child: AppCard(
                padding: EdgeInsets.symmetric(vertical: context.spacing.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final answer in answers) _AnswerRow(answer: answer),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  static String _refusalText(
    TunnelCheckRefusal refusal,
    AppLocalizations l10n,
  ) => switch (refusal) {
    TunnelCheckRefusal.noSession => l10n.serviceTunnelConnectFirst,
    TunnelCheckRefusal.proxyMode => l10n.serviceTunnelProxy,
    TunnelCheckRefusal.appPastTunnel => l10n.serviceTunnelAppPast,
    TunnelCheckRefusal.routeUnknown => l10n.serviceTunnelRouteUnknown,
    TunnelCheckRefusal.sessionChanged => l10n.serviceTunnelSessionChanged,
  };
}

String _routeLabel(AppLocalizations l10n, Server server, ExitAnswers exit) {
  final source = exit.source;
  final entrances = source == null
      ? const <ContainerConfig>[]
      : pinnedExitsOf(server)[source] ?? const <ContainerConfig>[];
  return switch (exit.route) {
    ExitRoute.machine => l10n.serviceAvailabilityMachineRoute,
    ExitRoute.warp => l10n.serviceAvailabilityWarpExit,
    ExitRoute.pinned => l10n.serviceAvailabilityPinnedExit(
      entrances
          .map((entrance) => entranceLabel(server, entrance, l10n))
          .join(', '),
    ),
  };
}

String _countOf(AppLocalizations l10n, Iterable<ServiceAnswer> answers) =>
    l10n.serviceAvailabilityCount(
      answers.where((answer) => answer.reach == ServiceReach.available).length,
      answers.length,
    );

/// How many services the server lets in, and with several ways out a well per
/// way. The one check the screen runs is repeated only from here.
class _CheckStage extends StatelessWidget {
  const _CheckStage({
    required this.server,
    required this.check,
    required this.onRecheck,
  });

  final Server server;
  final AsyncValue<ServiceCheck> check;
  final VoidCallback onRecheck;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (status, tone, exits) = switch (check) {
      AsyncLoading() || AsyncValue(isLoading: true) => (
        l10n.serviceAvailabilityChecking,
        AppStatusTone.neutral,
        const <ExitAnswers>[],
      ),
      AsyncError(:final error) => (
        error is AppFailure
            ? error.localized(l10n)
            : l10n.serviceAvailabilityFailed,
        AppStatusTone.danger,
        const <ExitAnswers>[],
      ),
      AsyncData(value: CurlMissing()) => (
        l10n.serviceAvailabilityNoCurl,
        AppStatusTone.danger,
        const <ExitAnswers>[],
      ),
      AsyncData(value: ServicesAnswered(:final exits)) => (
        _countOf(l10n, exits.expand((exit) => exit.answers)),
        toneOfServices(exits.expand((exit) => exit.answers)),
        exits,
      ),
    };

    return AppStage(
      title: l10n.serviceAvailabilityStageTitle,
      status: status,
      tone: tone,
      trailing: check.isLoading
          ? SizedBox.square(
              dimension: kMinInteractiveDimension,
              child: Center(
                child: AppButtonSpinner(color: context.colors.textSecondary),
              ),
            )
          : AppIconButton(
              icon: AppIcons.refresh,
              tooltip: l10n.serviceAvailabilityRecheck,
              onPressed: onRecheck,
            ),
      child: exits.length < 2
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, exit) in exits.indexed) ...[
                  if (index > 0) SizedBox(height: context.spacing.sm),
                  _ExitWell(server: server, exit: exit),
                ],
              ],
            ),
    );
  }
}

class _ExitWell extends StatelessWidget {
  const _ExitWell({required this.server, required this.exit});

  final Server server;
  final ExitAnswers exit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final answers = exit.answers;
    final available = answers
        .where((answer) => answer.reach == ServiceReach.available)
        .length;

    return AppStageWell(
      icon: switch (exit.route) {
        ExitRoute.machine => AppIcons.server,
        ExitRoute.warp => AppIcons.iconNetwork,
        ExitRoute.pinned => AppIcons.transportWired,
      },
      title: _routeLabel(l10n, server, exit),
      detail: _countOf(l10n, answers),
      tone: toneOfServices(answers),
      fill: answers.isEmpty ? null : available / answers.length,
    );
  }
}

/// The address it leaves from heads the rows of a pinned way out.
class _Exit extends StatelessWidget {
  const _Exit({required this.server, required this.exit, required this.titled});

  final Server server;
  final ExitAnswers exit;
  final bool titled;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final source = exit.route == ExitRoute.pinned ? exit.source : null;

    return AppSection(
      label: titled
          ? _routeLabel(l10n, server, exit)
          : l10n.serviceAvailabilityServices,
      child: AppCard(
        padding: EdgeInsets.symmetric(vertical: context.spacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (source != null)
              AppListTile(
                title: source,
                titlePrivacy: PrivacyCategory.addresses,
                monospace: true,
                icon: AppIcons.transportWired,
              ),
            for (final answer in exit.answers) _AnswerRow(answer: answer),
          ],
        ),
      ),
    );
  }
}

/// The screen it opens takes the refusals at hand as its first choice.
class _ToWarp extends StatelessWidget {
  const _ToWarp({required this.server, required this.exits});

  final Server server;
  final List<ExitAnswers> exits;

  @override
  Widget build(BuildContext context) {
    final offered = const WarpExitPatch().containers;
    final candidate = server.tunnelContainers
        .where(
          (container) =>
              offered.contains(container.container) &&
              !container.hasPatch(ServerPatchId.multihop),
        )
        .firstOrNull;
    final refused =
        exits
            .where((exit) => exit.route == ExitRoute.machine)
            .firstOrNull
            ?.answers
            .any((answer) => answer.reach == ServiceReach.unsupported) ??
        false;
    if (candidate == null ||
        !refused ||
        server.tunnelContainers.any(
          (container) => container.hasPatch(ServerPatchId.warpExit),
        )) {
      return const SizedBox.shrink();
    }

    return AppCard(
      padding: EdgeInsets.zero,
      child: AppNavigationTile(
        title: AppLocalizations.of(context).serviceAvailabilityToWarp,
        icon: AppIcons.iconNetwork,
        onTap: () => context.push(
          '${AppRoutes.warpExit}?id=${server.id}'
          '&container=${candidate.containerName}',
        ),
      ),
    );
  }
}

/// Offers the flag of the country the services named. An icon the owner chose
/// is left alone, and so is a server whose entrances leave by other addresses.
class _Flag extends ConsumerWidget {
  const _Flag({required this.server, required this.exits});

  final Server server;
  final List<ExitAnswers> exits;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final ways = exits.where((exit) => exit.route != ExitRoute.warp);
    final country = ways.length == 1 ? countryOfExit(ways.single) : null;
    final icon = server.icon;
    if (country == null ||
        country == server.country ||
        (icon != null && icon is! FlagIcon) ||
        !(ref.watch(flagCountriesProvider).value?.contains(country) ?? false)) {
      return const SizedBox.shrink();
    }
    final names = ref
        .watch(
          countryNamesProvider(Localizations.localeOf(context).languageCode),
        )
        .value;

    return AppCard(
      padding: EdgeInsets.zero,
      child: AppListTile(
        title: l10n.serviceAvailabilityFlag(
          names?.nameOf(country) ?? country.toUpperCase(),
        ),
        subtitle: l10n.serviceAvailabilityFlagMessage,
        icon: AppIcons.serviceReach,
        onTap: () async {
          final toasts = ref.read(toastQueueProvider.notifier);
          final result = await ref
              .read(serversControllerProvider.notifier)
              .setIcon(server.id, FlagIcon(country));
          switch (result) {
            case Success():
              toasts.success(l10n.commonSaved);
            case Failure(:final failure):
              toasts.error(failure.localized(l10n));
          }
        },
      ),
    );
  }
}

class _Chains extends ConsumerWidget {
  const _Chains({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final exitIds = {
      for (final container in server.containers)
        if (chainExitOf(container) case final exit?
            when exit.serverId != server.id)
          exit.serverId,
    };
    if (exitIds.isEmpty) return const SizedBox.shrink();
    final servers = ref.watch(serversControllerProvider).value?.servers;

    return AppSection(
      label: l10n.serviceAvailabilityChains,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            for (final id in exitIds)
              switch (servers?.withId(id)) {
                null => AppListTile(
                  title: l10n.multihopExitMissing,
                  icon: AppIcons.warning,
                ),
                final Server exit when exit.credentials == null => AppListTile(
                  title: exit.name,
                  titlePrivacy: PrivacyCategory.names,
                  subtitle: l10n.serviceAvailabilityChainNoAccess,
                  icon: AppIcons.server,
                ),
                final Server exit => AppNavigationTile(
                  title: exit.name,
                  titlePrivacy: PrivacyCategory.names,
                  subtitle: l10n.serviceAvailabilityChainMessage,
                  icon: AppIcons.server,
                  onTap: () => context.push(
                    '${AppRoutes.serviceAvailability}?id=${exit.id}',
                  ),
                ),
              },
          ],
        ),
      ),
    );
  }
}

/// The verdict stands at the end of the row and wraps there, the service's
/// name keeps its width.
class _AnswerRow extends StatelessWidget {
  const _AnswerRow({required this.answer});

  final ServiceAnswer answer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final style = context.typography.body;
    final tone = toneOfServices([answer]);
    final verdict = serviceVerdict(l10n, answer.reach);
    final region = answer.region;

    return MergeSemantics(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: spacing.lg,
            vertical: spacing.sm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: AppIconSize.md,
                height: lineHeightOf(context, style),
                child: Center(child: _Dot(color: tone.color(colors))),
              ),
              SizedBox(width: spacing.md),
              Text(serviceName(l10n, answer.service), style: style),
              SizedBox(width: spacing.md),
              Expanded(
                child: Text(
                  region == null ? verdict : '$verdict · $region',
                  textAlign: TextAlign.end,
                  style: style.copyWith(color: colors.textSecondary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  static const double _size = 8;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: _size,
      height: _size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    ),
  );
}
