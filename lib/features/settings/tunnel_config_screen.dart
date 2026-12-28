import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/text_panel.dart';
import 'privacy_providers.dart';
import 'tunnel_config_providers.dart';

enum _View { running, next, changes }

class TunnelConfigScreen extends ConsumerStatefulWidget {
  const TunnelConfigScreen({super.key});

  @override
  ConsumerState<TunnelConfigScreen> createState() => _TunnelConfigScreenState();
}

class _TunnelConfigScreenState extends ConsumerState<TunnelConfigScreen> {
  _View _view = _View.running;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final snapshot = ref.watch(shownTunnelConfigProvider);
    final shown = snapshot.value;
    final drift = shown?.drift;
    final view = drift == null ? _View.running : _view;
    final failure = switch ((snapshot, shown?.text)) {
      (AsyncValue(hasError: true), _) => l10n.failureConfigMalformed,
      (_, Failure(:final failure)) when view != _View.changes =>
        failure.localized(l10n),
      _ => null,
    };

    final (text, lines, changes) = switch ((view, drift)) {
      (_View.next, final drift?) => (drift.next.text, drift.next.lines, null),
      (_View.changes, final drift?) => switch (drift.changes) {
        (:final text, :final lines) when lines.isNotEmpty => (
          text,
          null,
          lines,
        ),
        _ => (null, null, null),
      },
      _ => switch (shown?.text) {
        Success(:final value) => (value.text, value.lines, null),
        _ => (null, null, null),
      },
    };

    return AppScreen(
      title: l10n.screenTunnelConfig,
      scrollable: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (drift != null) ...[
            AppSegmented<_View>(
              segments: [
                AppSegment(
                  value: _View.running,
                  label: l10n.tunnelConfigViewRunning,
                ),
                AppSegment(value: _View.next, label: l10n.tunnelConfigViewNext),
                AppSegment(
                  value: _View.changes,
                  label: l10n.tunnelConfigViewChanges,
                ),
              ],
              value: view,
              onChanged: (chosen) => setState(() => _view = chosen),
            ),
            SizedBox(height: spacing.md),
          ],
          if (shown != null) ...[
            switch ((view, shown.origin)) {
              (_View.next, _) => AppHint(
                title: l10n.tunnelConfigChangedTitle,
                text: l10n.tunnelConfigAfterReconnect,
              ),
              (_View.changes, _) => AppHint(
                title: l10n.tunnelConfigChangesTitle,
                text: l10n.tunnelConfigChangesNote,
              ),
              (_, TunnelConfigOrigin.running) => AppHint(
                title: l10n.tunnelConfigRunning,
              ),
              (_, TunnelConfigOrigin.next) => AppHint(
                title: l10n.tunnelConfigNext,
              ),
              (_, TunnelConfigOrigin.raisedElsewhere) => AppHint(
                title: l10n.tunnelConfigRaisedElsewhere,
              ),
            },
            SizedBox(height: spacing.sm),
          ],
          if (failure != null) ...[
            AppBanner(kind: AppMessageKind.error, message: failure),
            SizedBox(height: spacing.md),
          ],
          Expanded(
            child: TextPanel(
              text: text,
              jsonLines: lines,
              jsonChanges: changes,
              placeholder: switch (snapshot) {
                AsyncValue(hasError: true) => null,
                AsyncValue(hasValue: false) => l10n.loggingReading,
                _ => switch ((view, drift?.changes, shown?.text)) {
                  (_View.changes, null, _) => l10n.tunnelConfigChangesTooMany,
                  (_View.changes, (text: _, lines: []), _) =>
                    l10n.tunnelConfigChangesHidden,
                  (_View.changes, _, _) => null,
                  (_, _, null) => l10n.homeNoServer,
                  (_, _, Failure()) || (_, _, Success()) => null,
                },
              },
              privacy: PrivacyCategory.links,
              topAction: PanelAction(
                icon: AppIcons.copy,
                tooltip: l10n.commonCopy,
                onPressed: text == null
                    ? null
                    : () => unawaited(copyText(ref, l10n, text)),
              ),
            ),
          ),
          SizedBox(height: spacing.sm),
          AppHint(
            title: l10n.tunnelConfigSecretsHidden,
            text: l10n.tunnelConfigShownValues,
          ),
        ],
      ),
    );
  }
}
