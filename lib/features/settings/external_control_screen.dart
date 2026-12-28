import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/setting_anchor.dart';
import 'external_control_providers.dart';
import 'privacy_providers.dart';

class ExternalControlScreen extends ConsumerWidget {
  const ExternalControlScreen({super.key});

  static const List<String> actions = ['connect', 'disconnect', 'toggle'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final settings = ref.watch(externalControlControllerProvider);
    final enabled = settings.enabled;

    return AppScreen(
      title: l10n.screenExternalControl,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingAnchor(
                link: SettingLink.applicationExternalControlEnable,
                child: AppStage(
                  title: l10n.externalControlEnable,
                  status: enabled
                      ? l10n.externalControlStatusOn
                      : l10n.externalControlStatusOff,
                  tone: enabled ? AppStatusTone.good : AppStatusTone.neutral,
                  value: enabled,
                  onChanged: (enabled) => unawaited(
                    _told(
                      ref,
                      l10n,
                      ref
                          .read(externalControlControllerProvider.notifier)
                          .set(enabled: enabled),
                    ),
                  ),
                  child: enabled
                      ? AppStageWell(
                          title: settings.secret,
                          detail: l10n.externalControlSecret,
                          monospace: true,
                          titlePrivacy: PrivacyCategory.secrets,
                          onTap: () =>
                              unawaited(copyText(ref, l10n, settings.secret)),
                          action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
                        )
                      : null,
                ),
              ),
              SizedBox(height: spacing.sm),
              AppHint(title: l10n.externalControlMessage),
              AppReveal(
                child: enabled
                    ? Padding(
                        padding: EdgeInsets.only(top: spacing.sm),
                        child: AppBanner(
                          kind: AppMessageKind.warning,
                          message: l10n.externalControlWarning,
                        ),
                      )
                    : null,
              ),
            ],
          ),
          AppReveal(child: enabled ? _Commands(secret: settings.secret) : null),
          AppReveal(
            child: enabled
                ? AppSection(
                    label: l10n.externalControlSecret,
                    footnote: AppHint(
                      title: l10n.externalControlRegenerateMessage,
                    ),
                    child: AppHoldButton(
                      label: l10n.externalControlRegenerate,
                      icon: AppIcons.reconnect,
                      confirmMessage: l10n.externalControlRegenerateMessage,
                      onConfirmed: () => unawaited(
                        _told(
                          ref,
                          l10n,
                          ref
                              .read(externalControlControllerProvider.notifier)
                              .regenerate(),
                        ),
                      ),
                    ),
                  )
                : null,
          ),
        ],
      ),
    );
  }

  Future<void> _told(
    WidgetRef ref,
    AppLocalizations l10n,
    Future<Result<void>> change,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    if (await change case Failure(:final failure)) {
      toasts.failure(failure, l10n);
    }
  }
}

/// The component is named in full: an implicit broadcast does not reach a
/// manifest receiver since Android 8.
class _Commands extends ConsumerWidget {
  const _Commands({required this.secret});

  final String secret;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.externalControlCommands,
      footnote: AppHint(title: l10n.externalControlPlugin),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, action)
                in ExternalControlScreen.actions.indexed) ...[
              if (index > 0) SizedBox(height: context.spacing.sm),
              AppStageWell(
                title: _commandOf(action, secret),
                monospace: true,
                titlePrivacy: PrivacyCategory.secrets,
                onTap: () =>
                    unawaited(copyText(ref, l10n, _commandOf(action, secret))),
                action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _commandOf(String action, String secret) =>
      'am broadcast -a io.verqis.client.action.external.$action \\\n'
      '  -n $_applicationId/io.verqis.client.ExternalControlReceiver \\\n'
      '  --es secret $secret';

  static const String _applicationId = kDebugMode
      ? '$androidApplicationId$androidDebugSuffix'
      : androidApplicationId;
}

/// Both as `android/app/build.gradle.kts` sets them, held equal by a test.
const String androidApplicationId = 'io.verqis.client';
const String androidDebugSuffix = '.debug';
