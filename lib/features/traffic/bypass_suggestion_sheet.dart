import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/traffic/bypass_suggestion.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import 'app_groups.dart';
import 'apps_providers.dart';
import 'installed_app_row.dart';
import 'traffic_providers.dart';

/// Nothing is ticked until a person ticks it.
Future<void> showBypassSuggestionSheet(BuildContext context) =>
    showAppSheet<void>(
      context: context,
      title: AppLocalizations.of(context).appBypassSuggestTitle,
      scrolls: false,
      builder: (context) => const _Suggestions(),
    );

class _Suggestions extends ConsumerStatefulWidget {
  const _Suggestions();

  @override
  ConsumerState<_Suggestions> createState() => _SuggestionsState();
}

class _SuggestionsState extends ConsumerState<_Suggestions> {
  final Set<String> _chosen = <String>{};
  bool _busy = false;

  Future<void> _apply(Set<String> apps) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    final stored = await ref
        .read(trafficPolicyControllerProvider.notifier)
        .bypassApps(apps, onDesktop: false);
    if (!mounted) return;
    switch (stored) {
      case Failure(:final failure):
        setState(() => _busy = false);
        toasts.failure(failure, l10n);
      case Success(value: final left):
        toasts.success(
          l10n.appBypassApplied,
          description: leftOffGroupText(ref, l10n, left),
        );
        Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final inset = EdgeInsets.symmetric(horizontal: spacing.lg);
    final leaving = {
      ..._chosen,
      for (final (:app, signals: _, :apps)
          in ref.watch(bypassCandidatesProvider).value ??
              const <BypassCandidate>[])
        if (_chosen.contains(app.packageName)) ...apps,
    };

    return switch (ref.watch(bypassCandidatesProvider)) {
      AsyncError(:final error) => Padding(
        padding: inset,
        child: AppBanner(
          kind: AppMessageKind.error,
          title: l10n.appSplitFailedTitle,
          message: error is AppFailure
              ? error.localized(l10n)
              : l10n.appSplitFailedTitle,
        ),
      ),
      // Kept while a changed policy or package has them chosen anew.
      AsyncValue(:final value?) => switch (value) {
        final candidates when candidates.isEmpty => Padding(
          padding: inset,
          child: Text(
            l10n.appBypassSuggestNone,
            style: context.typography.body.copyWith(
              color: context.colors.textMuted,
            ),
          ),
        ),
        final candidates => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: candidates.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Padding(
                      padding: inset.copyWith(bottom: spacing.sm),
                      child: _Explanation(policy: policy),
                    );
                  }
                  final (:app, :signals, apps: _) = candidates[index - 1];
                  final checked = _chosen.contains(app.packageName);
                  void toggle(bool value) => setState(
                    () => value
                        ? _chosen.add(app.packageName)
                        : _chosen.remove(app.packageName),
                  );
                  return Semantics(
                    checked: checked,
                    child: InstalledAppRow(
                      app: app,
                      detail: signals
                          .map((signal) => _signalLabel(signal, l10n))
                          .join(' · '),
                      onTap: _busy ? () {} : () => toggle(!checked),
                      trailing: AppCheckbox(
                        value: checked,
                        onChanged: _busy ? null : toggle,
                        label: null,
                      ),
                    ),
                  );
                },
              ),
            ),
            if (policy.bypassEmptiesList(leaving, onDesktop: false))
              Padding(
                padding: inset.copyWith(top: spacing.sm),
                child: AppStatusLine(
                  text: l10n.appBypassEmptiesList,
                  tone: AppStatusTone.warning,
                ),
              ),
            SizedBox(height: spacing.md),
            Padding(
              padding: inset,
              child: AppButton(
                label: l10n.appBypassSuggestApply,
                loading: _busy,
                expand: true,
                onPressed: _chosen.isEmpty || _busy
                    ? null
                    : () => unawaited(_apply(leaving)),
              ),
            ),
          ],
        ),
      },
      _ => const Center(child: AppProgress()),
    };
  }
}

class _Explanation extends StatelessWidget {
  const _Explanation({required this.policy});

  final TrafficPolicy policy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.appBypassSuggestMessage),
        SizedBox(height: spacing.md),
        AppBanner(
          kind: AppMessageKind.warning,
          message: l10n.appBypassSuggestCaution,
        ),
        if (!policy.appListActs(onDesktop: false)) ...[
          SizedBox(height: spacing.sm),
          AppHint(
            title: policy.bypassingAppsReplacesList(onDesktop: false)
                ? '${l10n.appBypassSuggestTurnsOn} '
                      '${l10n.appBypassSuggestReplaces}'
                : l10n.appBypassSuggestTurnsOn,
          ),
        ],
      ],
    );
  }
}

String _signalLabel(BypassSignal signal, AppLocalizations l10n) =>
    switch (signal) {
      BypassSignal.domesticPackage => l10n.appBypassSignalPackage,
      BypassSignal.domesticStore => l10n.appBypassSignalStore,
    };
