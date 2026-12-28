import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/traffic/dns_transport.dart';
import '../../domain/traffic/resolver_check.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_status_pill.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/private_text.dart';
import '../home/connection_providers.dart';
import '../networks/network_labels.dart';
import '../servers/server_labels.dart';
import '../servers/servers_providers.dart';
import '../traffic/traffic_providers.dart';
import 'dns_pair_providers.dart';
import 'dns_transport_labels.dart';

/// The pair typed and not stored, with how far each address gets. Folded away
/// while the fields hold the stored pair.
class ResolverPairScene extends ConsumerWidget {
  const ResolverPairScene({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pair = ref.watch(pendingResolverPairProvider);
    return AppReveal(
      child: pair == null
          ? null
          : Padding(
              padding: EdgeInsets.only(bottom: context.spacing.lg),
              child: _Scene(pair: pair),
            ),
    );
  }
}

class _Scene extends ConsumerWidget {
  const _Scene({required this.pair});

  final PendingResolverPair pair;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ResolversStage(
          title: l10n.dnsPairTitle,
          unchecked: l10n.dnsPairUnchecked,
          addresses: pair.addresses,
          transport: pair.transport,
          reading: ref.watch(resolverPairCheckProvider),
          onCheck: () {
            closeKeyboard();
            unawaited(ref.read(resolverPairCheckProvider.notifier).check());
          },
        ),
        if (_acting(l10n) case final String line) AppHint(title: line),
      ],
    );
  }

  /// Which resolvers a session on the active server would ask with this pair
  /// stored.
  String? _acting(AppLocalizations l10n) => switch (pair.acting) {
    _ when pair.addresses.isEmpty => null,
    null => null,
    [] => l10n.dnsPairSystemDns,
    final acting when acting.join(' ') == pair.addresses.join(' ') =>
      l10n.dnsPairActs,
    final acting => l10n.dnsPairOverruled(acting.join(', ')),
  };
}

/// How far [addresses] get under [transport] through the live session.
class ResolversStage extends ConsumerWidget {
  const ResolversStage({
    required this.title,
    required this.unchecked,
    required this.addresses,
    required this.transport,
    required this.reading,
    required this.onCheck,
    super.key,
  });

  final String title;

  final String unchecked;
  final List<String> addresses;
  final DnsTransport transport;
  final ResolverPairReading? reading;
  final VoidCallback onCheck;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final reading = this.reading;
    final connected =
        ref.watch(connectionStateControllerProvider) ==
        ConnectionStatus.connected;
    final supported =
        transport != DnsTransport.quic || ref.watch(quicPairCheckedProvider);
    final checkable = supported && connected;
    final running = reading?.running ?? false;
    final (status, tone) = _standing(
      l10n,
      reading,
      supported: supported,
      connected: connected,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppStage(
          title: title,
          status: status,
          tone: tone,
          trailing: AppSquareButton(
            icon: reading == null ? AppIcons.measure : AppIcons.refresh,
            label: reading == null
                ? l10n.dnsPairCheck
                : l10n.dnsUpstreamRecheck,
            compact: true,
            loading: running,
            onPressed: !checkable || running ? null : onCheck,
          ),
          child: addresses.isEmpty
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  spacing: context.spacing.sm,
                  children: [
                    for (final (index, address) in addresses.indexed)
                      _AddressStages(
                        address: address,
                        role: index == 0 ? l10n.dnsPrimary : l10n.dnsSecondary,
                        transport: transport,
                        reading: reading,
                      ),
                  ],
                ),
        ),
        if (reading != null && !running && reading.answers.values.any(_asked))
          _Scope(reading: reading),
      ],
    );
  }

  static bool _asked(ResolverCheck? check) => check != null;

  (String, AppStatusTone) _standing(
    AppLocalizations l10n,
    ResolverPairReading? reading, {
    required bool supported,
    required bool connected,
  }) {
    if (!supported) {
      return (l10n.dnsPairNoQuic, AppStatusTone.neutral);
    }
    if (!connected ||
        reading != null &&
            !reading.running &&
            !reading.answers.values.any(_asked)) {
      return (l10n.dnsPairNoSession, AppStatusTone.neutral);
    }
    if (reading == null) return (unchecked, AppStatusTone.neutral);
    if (reading.running) return (l10n.dnsPairChecking, AppStatusTone.neutral);
    return (
      l10n.dnsPairAnswered(
        transport.isEncrypted
            ? dnsTransportName(l10n, transport)
            : dnsTransportCaption(l10n, transport),
        reading.answering,
        reading.asked.length,
      ),
      switch (reading.answering) {
        0 => AppStatusTone.danger,
        final answering when answering < reading.asked.length =>
          AppStatusTone.warning,
        _ => AppStatusTone.good,
      },
    );
  }
}

class _Scope extends ConsumerWidget {
  const _Scope({required this.reading});

  final ResolverPairReading reading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final server = switch (reading.serverId) {
      final id? => ref.watch(serverByIdProvider(id)),
      null => null,
    };
    final network = reading.network;
    if (server == null || network == null) {
      return AppHint(title: l10n.dnsPairScopeHere);
    }
    final title = serverTitle(server, l10n);
    final name = switch (ref.serverNamePrivacyOf(server)) {
      final category? => PrivateText.textOf(ref, title, category),
      null => title,
    };
    return AppHint(
      title: l10n.dnsPairScope(name, transportLabel(l10n, network)),
    );
  }
}

class _AddressStages extends StatelessWidget {
  const _AddressStages({
    required this.address,
    required this.role,
    required this.transport,
    required this.reading,
  });

  final String address;
  final String role;
  final DnsTransport transport;
  final ResolverPairReading? reading;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final muted = context.typography.label.copyWith(color: colors.textMuted);
    final asked = reading?.answers.containsKey(address) ?? false;
    final check = reading?.answers[address];
    final (pill, tone) = switch (check) {
      _ when reading?.asking == address => (
        l10n.dnsPairChecking,
        AppStatusTone.neutral,
      ),
      null => (l10n.dnsPairUnknown, AppStatusTone.neutral),
      ResolverCheck(answers: true) => (l10n.dnsPairAnswers, AppStatusTone.good),
      _ => (l10n.dnsUpstreamResolverSilent, AppStatusTone.danger),
    };
    final detail = switch (check) {
      final check? => _detail(l10n, check),
      null => asked ? l10n.dnsPairCannotAsk : null,
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceSunken,
        borderRadius: context.radii.mdAll,
      ),
      child: Padding(
        padding: EdgeInsets.all(spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: spacing.sm,
              runSpacing: spacing.xs,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(address, style: context.typography.mono),
                    Text(role, style: muted),
                  ],
                ),
                AppStatusPill(text: pill, tone: tone),
              ],
            ),
            SizedBox(height: spacing.md),
            // The pill and the line below say the same to a screen reader.
            ExcludeSemantics(
              child: _StageMarks(transport: transport, check: check),
            ),
            if (detail != null) ...[
              SizedBox(height: spacing.md),
              Text(detail, style: muted.copyWith(color: colors.textSecondary)),
            ],
          ],
        ),
      ),
    );
  }

  String _detail(AppLocalizations l10n, ResolverCheck check) {
    final port = transport.port;
    return switch ((check.failedAt, check.failure)) {
      (null, _) => l10n.dnsPairTimes(
        _time(l10n, check.first),
        _time(l10n, check.repeat),
      ),
      (ResolverStage.connection, ResolverStageFailure.silent) =>
        transport == DnsTransport.quic
            ? l10n.dnsPairUdpSilent(port)
            : l10n.dnsPairPortSilent(port),
      (ResolverStage.connection, _) => l10n.dnsPairPortClosed(port),
      (ResolverStage.tls, _) =>
        transport == DnsTransport.quic
            ? l10n.dnsPairQuicFailed(port)
            : l10n.dnsPairTlsFailed,
      (ResolverStage.certificate, ResolverStageFailure.name) =>
        switch (check.issuedTo) {
          final name? => l10n.dnsPairCertificateName(name, address),
          null => l10n.dnsPairCertificateFailed,
        },
      (ResolverStage.certificate, ResolverStageFailure.untrusted) =>
        l10n.dnsPairCertificateUntrusted,
      (ResolverStage.certificate, ResolverStageFailure.expired) =>
        l10n.dnsPairCertificateExpired,
      (ResolverStage.certificate, _) => l10n.dnsPairCertificateFailed,
      (ResolverStage.answer, ResolverStageFailure.silent) =>
        l10n.dnsPairAnswerSilent,
      (ResolverStage.answer, ResolverStageFailure.declined) =>
        l10n.dnsPairAnswerDeclined,
      (ResolverStage.answer, ResolverStageFailure.foreign) =>
        l10n.dnsPairAnswerForeign,
      (ResolverStage.answer, _) => l10n.dnsPairAnswerFailed,
    };
  }

  String _time(AppLocalizations l10n, Duration? taken) => taken == null
      ? l10n.dnsMeasureSilent
      : l10n.dnsMeasureMs(taken.inMilliseconds);
}

/// Ticks up to the stage that failed, dashes past it. In a row where the names
/// fit, wrapped in large text.
class _StageMarks extends StatelessWidget {
  const _StageMarks({required this.transport, required this.check});

  final DnsTransport transport;
  final ResolverCheck? check;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final failedAt = check?.failedAt;
    final marks = [
      for (final stage in ResolverStage.of(transport))
        (
          name: switch (stage) {
            ResolverStage.connection => l10n.dnsStageConnection,
            ResolverStage.tls when transport == DnsTransport.quic =>
              l10n.dnsStageQuic,
            ResolverStage.tls => l10n.dnsStageTls,
            ResolverStage.certificate => l10n.dnsStageCertificate,
            ResolverStage.answer => l10n.dnsStageAnswer,
          },
          glyph: switch (failedAt) {
            _ when check == null => AppIcons.tileRemove,
            null => AppIcons.success,
            final failed when stage.index < failed.index => AppIcons.success,
            final failed when stage == failed => AppIcons.error,
            _ => AppIcons.tileRemove,
          },
          ink: switch (failedAt) {
            _ when check == null => colors.textMuted,
            null => colors.success,
            final failed when stage.index < failed.index => colors.success,
            final failed when stage == failed => colors.danger,
            _ => colors.textMuted,
          },
          failed: stage == failedAt,
        ),
    ];

    Widget mark(({String name, IconData glyph, Color ink, bool failed}) mark) =>
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(mark.glyph, size: AppIconSize.md, color: mark.ink),
            SizedBox(height: spacing.xs),
            Text(
              mark.name,
              textAlign: TextAlign.center,
              style: context.typography.label.copyWith(
                color: mark.failed ? colors.danger : colors.textSecondary,
              ),
            ),
          ],
        );

    if (isLargeText(context) || marks.length == 1) {
      return Wrap(
        spacing: spacing.lg,
        runSpacing: spacing.sm,
        children: [for (final each in marks) mark(each)],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final each in marks)
          Expanded(flex: _leastShare + each.name.length, child: mark(each)),
      ],
    );
  }

  /// Keeps a short name from a sliver beside a long one.
  static const int _leastShare = 4;
}

class ResolverPairFoot extends ConsumerStatefulWidget {
  const ResolverPairFoot({super.key});

  @override
  ConsumerState<ResolverPairFoot> createState() => _ResolverPairFootState();
}

class _ResolverPairFootState extends ConsumerState<ResolverPairFoot> {
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.md),
      child: Row(
        spacing: context.spacing.sm,
        children: [
          Expanded(
            child: AppButton(
              label: l10n.commonCancel,
              variant: AppButtonVariant.tonal,
              expand: true,
              onPressed: _saving
                  ? null
                  : ref.read(resolverPairDraftProvider.notifier).drop,
            ),
          ),
          Expanded(
            child: AppButton(
              label: l10n.dnsPairSave,
              expand: true,
              loading: _saving,
              onPressed: _saving ? null : () => unawaited(_save()),
            ),
          ),
        ],
      ),
    );
  }

  /// A refused write keeps the pair as typed, for the next press to try again.
  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final pair = ref.read(pendingResolverPairProvider);
    if (pair == null) return;
    final draft = ref.read(resolverPairDraftProvider.notifier);
    if (!pair.valid) return draft.judge();
    final toasts = ref.read(toastQueueProvider.notifier);
    final policies = ref.read(trafficPolicyControllerProvider.notifier);
    setState(() => _saving = true);
    try {
      if (!await _confirmed(l10n) || !mounted) return;
      switch (await policies.setResolvers(
        primary: pair.primary,
        secondary: pair.secondary,
      )) {
        case Failure(:final failure):
          toasts.failure(failure, l10n);
        case Success():
          if (mounted) draft.drop();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _confirmed(AppLocalizations l10n) async {
    final reading = ref.read(resolverPairCheckProvider);
    final silent = reading?.silent ?? const [];
    if (reading == null || silent.isEmpty) return true;
    return showAppConfirm(
      context: context,
      title: l10n.dnsPairSaveTitle,
      message: silent.length == reading.asked.length
          ? l10n.dnsPairSaveNone
          : l10n.dnsPairSaveOne(silent.join(', ')),
      confirmLabel: l10n.dnsUpstreamSaveAnyway,
      icon: AppIcons.warning,
    );
  }
}

/// Whether the DNS screen may go: a pair typed and not stored goes with it.
/// Answers at once with no such pair, so leaving takes no extra frame.
FutureOr<bool> confirmLeavingResolverPair(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  return container.read(pendingResolverPairProvider) == null
      ? true
      : _confirmLeaving(context, container);
}

Future<bool> _confirmLeaving(
  BuildContext context,
  ProviderContainer container,
) async {
  final l10n = AppLocalizations.of(context);
  final leaves = await showAppConfirm(
    context: context,
    title: l10n.dnsPairLeaveTitle,
    message: l10n.dnsPairLeaveMessage,
    confirmLabel: l10n.dnsPairLeave,
    cancelLabel: l10n.dnsPairStay,
    icon: AppIcons.warning,
  );
  if (leaves) container.read(resolverPairDraftProvider.notifier).drop();
  return leaves;
}
