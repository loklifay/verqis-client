import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/install/second_entrance.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../protocols/awg_parameters_card.dart';
import 'multihop_providers.dart';
import 'obfuscation_providers.dart';
import 'servers_providers.dart';

/// Every config already handed out stops working until its holder gets a new
/// file.
class ObfuscationScreen extends ConsumerStatefulWidget {
  const ObfuscationScreen({
    required this.serverId,
    this.containerName,
    super.key,
  });

  final String serverId;

  /// Null for the first entrance.
  final String? containerName;

  @override
  ConsumerState<ObfuscationScreen> createState() => _ObfuscationScreenState();
}

enum _Work { prepare, apply, applyPrepared, withdraw, rollBack }

class _ObfuscationScreenState extends ConsumerState<ObfuscationScreen> {
  /// Generated and not yet applied. Leaving the screen discards it.
  Map<String, Object?>? _draft;
  _Work? _working;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final server = _server();
    final container = awgEntranceOf(
      server,
      containerName: widget.containerName,
    );

    if (server != null && container != null && server.credentials == null) {
      return AppScreen(
        title: l10n.screenObfuscation,
        child: _OwnSet(container: container),
      );
    }
    if (server == null || container == null) {
      return AppScreen(
        title: l10n.screenObfuscation,
        child: AppEmptyState(
          icon: AppIcons.protocol,
          title: l10n.screenObfuscation,
          message: l10n.obfuscationUnavailable,
        ),
      );
    }

    final view = ref.watch(
      obfuscationControllerProvider(server.id, container.containerName),
    );

    return AppScreen(
      title: l10n.screenObfuscation,
      wide: true,
      child: switch (view) {
        AsyncValue(hasError: true, :final error) => AppBanner(
          kind: AppMessageKind.error,
          title: l10n.obfuscationFailedTitle,
          message: error is AppFailure
              ? error.localized(l10n)
              : l10n.obfuscationFailedMessage,
          action: AppButton(
            label: l10n.commonRetry,
            variant: AppButtonVariant.text,
            onPressed: () =>
                unawaited(_controller(server, container).refresh()),
          ),
        ),
        AsyncData(:final value) => _Body(
          view: value,
          draft: _draft,
          working: _working,
          onGenerate: () => unawaited(_generate(value)),
          onPrepare: () => unawaited(_prepare(server, container)),
          onApply: () => unawaited(_apply(server, container)),
          onApplyPrepared: () => unawaited(
            _run(
              _Work.applyPrepared,
              () => _controller(server, container).applyPrepared(),
              l10n.obfuscationApplied,
            ),
          ),
          onWithdraw: () => unawaited(
            _run(
              _Work.withdraw,
              () => _controller(server, container).withdraw(),
              l10n.obfuscationWithdrawn,
            ),
          ),
          onRollBack: () => unawaited(
            _run(
              _Work.rollBack,
              () => _controller(server, container).rollBack(),
              l10n.obfuscationRolledBack,
            ),
          ),
          onAccesses: () => unawaited(context.push(AppRoutes.share)),
          onAutotune: () => unawaited(
            context.push(
              '${AppRoutes.autotune}?id=${server.id}'
              '&container=${container.containerName}',
            ),
          ),
        ),
        _ => const Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: Center(child: AppProgress()),
        ),
      },
    );
  }

  ObfuscationController _controller(Server server, ContainerConfig container) =>
      ref.read(
        obfuscationControllerProvider(
          server.id,
          container.containerName,
        ).notifier,
      );

  Future<void> _generate(ObfuscationView view) async {
    final generated = await context.push<Map<String, Object?>>(
      '${AppRoutes.awgGenerator}?container=${view.docker.wireName}',
    );
    if (!mounted || generated == null || generated.isEmpty) return;
    setState(() => _draft = generated);
  }

  Future<void> _apply(Server server, ContainerConfig container) async {
    final draft = _draft;
    if (draft == null) return;
    await _run(
      _Work.apply,
      () => _controller(server, container).apply(draft),
      AppLocalizations.of(context).obfuscationApplied,
    );
    if (mounted) setState(() => _draft = null);
  }

  Future<void> _prepare(Server server, ContainerConfig container) async {
    final draft = _draft;
    if (draft == null) return;
    await _run(
      _Work.prepare,
      () => _controller(server, container).prepare(draft),
      AppLocalizations.of(context).obfuscationPreparedDone,
    );
    if (mounted) setState(() => _draft = null);
  }

  Future<void> _run(
    _Work work,
    Future<Result<void>> Function() action,
    String success,
  ) async {
    if (_working != null) return;
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _working = work);
    final result = await action();
    if (!mounted) return;
    setState(() => _working = null);

    switch (result) {
      case Success():
        toasts.success(success);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  Server? _server() => ref
      .watch(serversControllerProvider)
      .value
      ?.servers
      .withId(widget.serverId);
}

class _Body extends StatelessWidget {
  const _Body({
    required this.view,
    required this.draft,
    required this.working,
    required this.onGenerate,
    required this.onPrepare,
    required this.onApply,
    required this.onApplyPrepared,
    required this.onWithdraw,
    required this.onRollBack,
    required this.onAccesses,
    required this.onAutotune,
  });

  final ObfuscationView view;
  final Map<String, Object?>? draft;
  final _Work? working;
  final VoidCallback onGenerate;
  final VoidCallback onPrepare;
  final VoidCallback onApply;
  final VoidCallback onApplyPrepared;
  final VoidCallback onWithdraw;
  final VoidCallback onRollBack;
  final VoidCallback onAccesses;
  final VoidCallback onAutotune;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final proposed = draft;
    final prepared = view.prepared;
    final busy = working != null;
    final consequence = view.others.isEmpty
        ? l10n.obfuscationApplyMessage
        : l10n.obfuscationApplyConsequence;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _ChainsLeftBehind(),
        AppSectionColumns(
          blocks: [
            _Stage(view: view),
            if (prepared != null)
              AppSection(
                label: l10n.obfuscationPrepared,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppCard(
                      child: AwgParametersCard(
                        parameters: _union(view.current, prepared),
                        previous: _values(view.current),
                      ),
                    ),
                    SizedBox(height: spacing.sm),
                    AppHint(title: l10n.obfuscationPreparedHint),
                    SizedBox(height: spacing.md),
                    _Held(
                      label: l10n.obfuscationApply,
                      confirmTitle: l10n.obfuscationApplyTitle,
                      consequence: view.others.isEmpty
                          ? l10n.obfuscationApplyMessage
                          : l10n.obfuscationApplyPreparedConsequence,
                      loading: working == _Work.applyPrepared,
                      onConfirmed: busy ? null : onApplyPrepared,
                    ),
                    SizedBox(height: spacing.md),
                    AppButton(
                      label: l10n.obfuscationWithdraw,
                      variant: AppButtonVariant.tonal,
                      expand: true,
                      loading: working == _Work.withdraw,
                      onPressed: busy ? null : onWithdraw,
                    ),
                  ],
                ),
              ),
            if (proposed != null)
              AppSection(
                label: l10n.obfuscationProposed,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppCard(
                      child: AwgParametersCard(
                        parameters: _union(view.current, proposed),
                        previous: _values(view.current),
                      ),
                    ),
                    SizedBox(height: spacing.sm),
                    AppHint(title: l10n.obfuscationProposedHint),
                    SizedBox(height: spacing.md),
                    AppButton(
                      label: l10n.obfuscationPrepare,
                      expand: true,
                      loading: working == _Work.prepare,
                      onPressed: busy ? null : onPrepare,
                    ),
                    SizedBox(height: spacing.xs),
                    AppHint(
                      title: l10n.obfuscationPrepareHint,
                      text: l10n.obfuscationPrepareDetails,
                    ),
                    SizedBox(height: spacing.md),
                    _Held(
                      label: l10n.obfuscationApplyNow,
                      confirmTitle: l10n.obfuscationApplyTitle,
                      consequence: consequence,
                      loading: working == _Work.apply,
                      onConfirmed: busy ? null : onApply,
                    ),
                  ],
                ),
              ),
            _Affected(view: view, onAccesses: onAccesses),
            AppSection(
              label: l10n.obfuscationChange,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppNavigationTile(
                      title: proposed == null
                          ? l10n.obfuscationGenerate
                          : l10n.obfuscationGenerateAgain,
                      subtitle: l10n.obfuscationGenerateHint,
                      icon: AppIcons.protocol,
                      onTap: () {
                        if (!busy) onGenerate();
                      },
                    ),
                    AppNavigationTile(
                      title: l10n.obfuscationAutotune,
                      subtitle: l10n.obfuscationAutotuneHint,
                      icon: AppIcons.measure,
                      onTap: () {
                        if (!busy) onAutotune();
                      },
                    ),
                    if (view.canRollBack)
                      _RollBack(
                        consequence: consequence,
                        loading: working == _Work.rollBack,
                        onConfirmed: busy ? null : onRollBack,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Either set's parameters, so a dropped value still gets a row.
  static List<(String, String)> _union(
    Map<String, Object?> current,
    Map<String, Object?> proposed,
  ) => [
    for (final key in ConfigKeys.awgProtocolKeys)
      if (readString(proposed, key) case final String value)
        (key, value)
      else if (readString(current, key) != null)
        (key, '—'),
  ];

  static Map<String, String> _values(Map<String, Object?> settings) => {
    for (final (key, value) in _pairs(settings)) key: value,
  };
}

List<(String, String)> _pairs(Map<String, Object?> settings) => [
  for (final key in ConfigKeys.awgProtocolKeys)
    if (readString(settings, key) case final String value) (key, value),
];

/// The set the container runs, its generation and, while a set is prepared,
/// how many of the others have fetched it.
class _Stage extends StatelessWidget {
  const _Stage({required this.view});

  final ObfuscationView view;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final status = [
      if (view.version case final version?)
        l10n.obfuscationVersionIs(version.wireName),
      if (view.prepared != null && view.others.isNotEmpty)
        l10n.obfuscationPreparedTaken(
          view.prepareTaken.length,
          view.others.length,
        ),
    ];

    return AppStage(
      title: l10n.obfuscationCurrent,
      status: status.isEmpty ? null : status.join(' · '),
      child: AwgParametersCard(parameters: _pairs(view.current)),
    );
  }
}

/// Without SSH only the set this device holds can be shown, never changed.
class _OwnSet extends StatelessWidget {
  const _OwnSet({required this.container});

  final ContainerConfig container;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppStage(
          title: l10n.obfuscationCurrent,
          child: AwgParametersCard(
            parameters: _pairs(container.protocolConfig.client),
          ),
        ),
        SizedBox(height: spacing.sm),
        AppHint(title: l10n.serverDetailsObfuscationHint),
        SizedBox(height: spacing.sm),
        AppHint(title: l10n.obfuscationNeedsAccess),
      ],
    );
  }
}

/// A hold that cuts the accesses off, with what it costs under it.
class _Held extends StatelessWidget {
  const _Held({
    required this.label,
    required this.confirmTitle,
    required this.consequence,
    required this.loading,
    required this.onConfirmed,
  });

  final String label;
  final String confirmTitle;
  final String consequence;
  final bool loading;
  final VoidCallback? onConfirmed;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      AppHoldButton(
        label: label,
        tone: context.colors.warning,
        confirmTitle: confirmTitle,
        confirmMessage: consequence,
        loading: loading,
        onConfirmed: onConfirmed,
      ),
      SizedBox(height: context.spacing.xs),
      AppHint(title: consequence),
    ],
  );
}

class _RollBack extends StatefulWidget {
  const _RollBack({
    required this.consequence,
    required this.loading,
    required this.onConfirmed,
  });

  final String consequence;
  final bool loading;
  final VoidCallback? onConfirmed;

  @override
  State<_RollBack> createState() => _RollBackState();
}

class _RollBackState extends State<_RollBack> {
  bool _unfolded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppListTile(
          icon: AppIcons.undo,
          title: l10n.obfuscationRollBack,
          subtitle: l10n.obfuscationRollBackHint,
          trailing: Icon(
            _unfolded ? AppIcons.collapse : AppIcons.expand,
            size: AppIconSize.md,
            color: context.colors.textMuted,
          ),
          onTap: () => setState(() => _unfolded = !_unfolded),
        ),
        AppReveal(
          child: _unfolded
              ? Padding(
                  padding: EdgeInsets.fromLTRB(
                    spacing.lg,
                    0,
                    spacing.lg,
                    spacing.lg,
                  ),
                  child: _Held(
                    label: l10n.obfuscationRollBack,
                    confirmTitle: l10n.obfuscationRollBackTitle,
                    consequence: widget.consequence,
                    loading: widget.loading,
                    onConfirmed: widget.onConfirmed,
                  ),
                )
              : null,
        ),
      ],
    );
  }
}

class _Affected extends StatelessWidget {
  const _Affected({required this.view, required this.onAccesses});

  final ObfuscationView view;
  final VoidCallback onAccesses;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final others = view.others;

    return AppSection(
      label: l10n.obfuscationAffected,
      footnote: others.isEmpty
          ? null
          : AppHint(title: l10n.obfuscationAffectedHint),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: others.isEmpty
            ? AppListTile(title: l10n.obfuscationAffectedNone)
            : AppNavigationTile(
                title: l10n.obfuscationAffectedCount(others.length),
                icon: AppIcons.share,
                onTap: onAccesses,
              ),
      ),
    );
  }
}

/// Not a toast: nothing else in the application will ever say so.
class _ChainsLeftBehind extends ConsumerWidget {
  const _ChainsLeftBehind();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final left = ref.watch(chainsLeftBehindProvider);
    if (left.isEmpty) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.lg),
      child: AppBanner(
        kind: AppMessageKind.warning,
        message: l10n.multihopCarryFailed(left.join(', ')),
        action: AppButton(
          label: l10n.commonClose,
          variant: AppButtonVariant.text,
          onPressed: ref.read(chainsLeftBehindProvider.notifier).clear,
        ),
      ),
    );
  }
}
