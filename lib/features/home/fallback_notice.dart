import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/install/second_entrance.dart';
import '../../domain/connection/connection_fallback.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/connection/connection_variant.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../servers/server_labels.dart';
import '../servers/servers_providers.dart';
import '../settings/privacy_providers.dart';
import '../setup/setup_providers.dart';
import 'connection_fallback_providers.dart';
import 'connection_providers.dart';
import 'home_cause_providers.dart';
import 'next_attempt_providers.dart';

/// Silent until something has been fallen back to: a chain of one is just
/// «connecting».
class FallbackNotice extends ConsumerWidget {
  const FallbackNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fallback = ref.watch(connectionFallbackControllerProvider);
    if (fallback.phase == FallbackPhase.idle) return const SizedBox.shrink();
    final skippable = fallback.skippable ? fallback.current : null;
    if (fallback.phase == FallbackPhase.trying &&
        !fallback.isFallingBack &&
        skippable == null) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    // The ring counts the pause down by itself.
    final counted =
        fallback.phase == FallbackPhase.waiting &&
        ref.watch(nextAttemptProvider.select((next) => next != null));

    return Padding(
      padding: EdgeInsets.only(top: spacing.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!counted) ...[
            _Headline(fallback: fallback),
            if (fallback.isFallingBack) SizedBox(height: spacing.sm),
          ],
          if (fallback.leftSilent case final silent?)
            Padding(
              padding: EdgeInsets.only(bottom: spacing.xs),
              child: _Muted(
                text: l10n.homeFallbackDidNotWork(
                  _variantLabel(ref, silent, l10n),
                  l10n.homeFallbackWentSilent,
                ),
              ),
            ),
          for (final tried in fallback.tried)
            Padding(
              padding: EdgeInsets.only(bottom: spacing.xs),
              child: _TriedRow(tried: tried),
            ),
          if (skippable != null)
            AppButton(
              label: l10n.homeFallbackSkip,
              variant: AppButtonVariant.text,
              onPressed: () => ref
                  .read(connectionFallbackControllerProvider.notifier)
                  .skip(skippable),
            ),
          if (_blocksBetweenAttempts(ref, fallback)) ...[
            SizedBox(height: spacing.xs),
            _Muted(text: l10n.homeFallbackKillSwitch),
          ],
          if (fallback.refetch case final refetch?) ...[
            SizedBox(height: spacing.xs),
            _Muted(
              text: switch (refetch) {
                SubscriptionRefetch.asking => l10n.homeFallbackRefetching,
                SubscriptionRefetch.nothingNew =>
                  l10n.homeFallbackRefetchNothingNew,
                SubscriptionRefetch.failed => l10n.homeFallbackRefetchFailed,
              },
            ),
          ],
          if (_networkAfterRunningOut(ref, fallback, l10n)
              case final text?) ...[
            SizedBox(height: spacing.xs),
            _Muted(text: text),
          ],
        ],
      ),
    );
  }

  /// Strict mode keeps blocking between attempts, and a quiet machine looks
  /// broken unless told why.
  bool _blocksBetweenAttempts(WidgetRef ref, FallbackState fallback) {
    if (fallback.phase != FallbackPhase.waiting &&
        fallback.phase != FallbackPhase.offline) {
      return false;
    }
    return ref.watch(killSwitchStateControllerProvider) ==
        KillSwitchState.blocking;
  }

  /// Read from the service, not the policy. Null where nothing blocks.
  String? _networkAfterRunningOut(
    WidgetRef ref,
    FallbackState fallback,
    AppLocalizations l10n,
  ) {
    if (fallback.phase != FallbackPhase.exhausted) return null;
    if (ref.watch(killSwitchLiftedControllerProvider)) {
      return l10n.homeFallbackNetworkOpen;
    }
    return ref.watch(killSwitchStateControllerProvider) ==
            KillSwitchState.blocking
        ? l10n.homeFallbackNetworkClosed
        : null;
  }
}

/// Silent while there is another way in to move to: the chain does that by
/// itself, and only a machine with one door needs somebody to add a second.
class OneWayInAdvice extends ConsumerWidget {
  const OneWayInAdvice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(homeCauseControllerProvider) != HomeWarning.unanswered ||
        ref.watch(connectionFallbackControllerProvider).isRunning) {
      return const SizedBox.shrink();
    }
    final server = ref.watch(activeServerProvider);
    if (server == null || !hasOnlyOneWayIn(server)) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    ref.watch(setupControllerProvider);

    return Padding(
      padding: EdgeInsets.only(top: context.spacing.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Muted(text: l10n.homeOneWayInAdvice),
          SizedBox(height: context.spacing.xs),
          AppButton(
            label: l10n.serverAddSecondEntrance,
            icon: AppIcons.addServer,
            variant: AppButtonVariant.text,
            onPressed: () => unawaited(_start(context, ref, server)),
          ),
        ],
      ),
    );
  }

  Future<void> _start(
    BuildContext context,
    WidgetRef ref,
    Server server,
  ) async {
    final router = GoRouter.of(context);
    await ref
        .read(setupControllerProvider.notifier)
        .startSecondEntrance(server);
    await router.push(AppRoutes.setupProtocolSettings);
  }
}

class _Headline extends StatelessWidget {
  const _Headline({required this.fallback});

  final FallbackState fallback;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;

    final (text, color) = switch (fallback.phase) {
      FallbackPhase.trying => (
        l10n.homeFallbackAttempt(fallback.position, fallback.total),
        colors.textSecondary,
      ),
      FallbackPhase.picking => (l10n.homeFallbackPicking, colors.textSecondary),
      FallbackPhase.waiting => (l10n.homeFallbackWaiting, colors.textSecondary),
      FallbackPhase.offline => (l10n.homeFallbackOffline, colors.textSecondary),
      FallbackPhase.exhausted => (l10n.homeFallbackExhausted, colors.danger),
      FallbackPhase.idle => ('', colors.textMuted),
    };

    return Text(
      text,
      style: context.typography.label.copyWith(color: color),
      textAlign: TextAlign.center,
    );
  }
}

class _TriedRow extends ConsumerWidget {
  const _TriedRow({required this.tried});

  final TriedVariant tried;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final reason = switch (tried.failure) {
      VariantFailure.noHandshake => l10n.homeFallbackNoHandshake,
      VariantFailure.noAnswer => l10n.homeFallbackNoAnswer,
      VariantFailure.refused => l10n.homeFallbackRefused,
      VariantFailure.flapped => l10n.homeFallbackFlapped,
      VariantFailure.frozen => l10n.homeFallbackFrozen,
      VariantFailure.skipped => l10n.homeFallbackSkipped,
    };

    return _Muted(
      text: l10n.homeFallbackDidNotWork(
        _variantLabel(ref, tried.variant, l10n),
        reason,
      ),
    );
  }
}

/// A container name would be the docker one, which nobody chose.
String _variantLabel(
  WidgetRef ref,
  ConnectionVariant variant,
  AppLocalizations l10n,
) {
  final snapshot = ref.watch(serversControllerProvider).value;
  final server = snapshot?.servers
      .where((candidate) => candidate.id == variant.serverId)
      .firstOrNull;
  final container = server?.tunnelContainerNamed(variant.containerName);
  final protocol = server == null || container == null
      ? protocolLabel(container, l10n)
      : entranceLabel(server, container, l10n);
  final privacy = server == null
      ? null
      : serverNamePrivacy(server, group: snapshot?.catalog.groupOf(server.id));
  final hidden = privacy != null && ref.watch(privacyHidesProvider(privacy));
  final name = hidden ? '' : server?.name ?? '';
  return [
    if (name.isNotEmpty) name,
    protocol,
    if (variant.endpointPort case final port?) l10n.homeFallbackPort(port),
    if (variant.entrance != XrayEntrance.main)
      entranceName(variant.entrance, l10n),
    if (variant.cutHandshake) l10n.homeFallbackHandshakeCut,
    if (variant.secondSet) l10n.homeFallbackSecondSet,
    if (variant.viaSpareEntry) l10n.homeFallbackSpareEntry,
  ].join(' · ');
}

class _Muted extends StatelessWidget {
  const _Muted({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.typography.label.copyWith(color: context.colors.textMuted),
    textAlign: TextAlign.center,
  );
}
