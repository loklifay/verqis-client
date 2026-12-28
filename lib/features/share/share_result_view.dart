import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../data/share/share_export.dart';
import '../../data/share/share_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/privacy_providers.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/qr_codes_view.dart';
import 'share_providers.dart';

/// A sheet, so dismissing it does not undo the choice above. Where the issue
/// happened in place, [ShareResultView] stands there instead.
Future<void> showShareResult(
  BuildContext context,
  WidgetRef ref,
  AppLocalizations l10n,
) async {
  final state = ref.read(shareControllerProvider);
  if (state case AsyncError(:final error)) {
    ref
        .read(toastQueueProvider.notifier)
        .error(
          error is AppFailure
              ? error.localized(l10n)
              : l10n.failureConfigMalformed,
        );
    return;
  }
  final payload = state.value;
  if (payload == null) return;

  await showAppSheet<void>(
    context: context,
    title: l10n.shareResultTitle,
    builder: (context) => ShareResultView(payload: payload),
  );
  ref.read(shareControllerProvider.notifier).clear();
}

/// A code and text of the chosen key, and a file of the whole one.
class ShareResultView extends ConsumerStatefulWidget {
  const ShareResultView({required this.payload, super.key});

  final SharePayload payload;

  @override
  ConsumerState<ShareResultView> createState() => _ShareResultViewState();
}

class _ShareResultViewState extends ConsumerState<ShareResultView> {
  bool _full = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final payload = widget.payload;
    final whole = payload.whole;
    final shown = _full && whole != null
        ? whole
        : (text: payload.text, qrCodes: payload.qrCodes);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (whole != null) ...[
          AppSegmented<bool>(
            segments: [
              AppSegment(value: false, label: l10n.shareKeyShort),
              AppSegment(value: true, label: l10n.shareKeyFull),
            ],
            value: _full,
            onChanged: (full) => setState(() => _full = full),
          ),
          SizedBox(height: spacing.xs),
          Text(
            l10n.shareKeyFileFull,
            textAlign: TextAlign.center,
            style: context.typography.label.copyWith(color: colors.textMuted),
          ),
          SizedBox(height: spacing.md),
        ],
        // A reveal belongs to the key it was asked of.
        Center(
          child: QrCodesView(key: ValueKey(_full), codes: shown.qrCodes),
        ),
        SizedBox(height: spacing.lg),
        Container(
          constraints: const BoxConstraints(maxHeight: 148),
          padding: EdgeInsets.all(spacing.md),
          decoration: BoxDecoration(
            color: colors.surfaceRaised,
            borderRadius: context.radii.mdAll,
          ),
          child: SingleChildScrollView(
            child: PrivateText(
              shown.text,
              key: ValueKey(_full),
              category: PrivacyCategory.links,
              selectable: true,
              style: context.typography.mono.copyWith(color: colors.textMuted),
            ),
          ),
        ),
        if (payload.lost.isNotEmpty) ...[
          SizedBox(height: spacing.sm),
          Text(
            l10n.shareLinkLost(payload.lost.join(', ')),
            style: context.typography.label.copyWith(color: colors.warning),
          ),
        ],
        SizedBox(height: spacing.lg),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppSquareButton(
              icon: AppIcons.copy,
              label: l10n.commonCopy,
              onPressed: () => unawaited(copyText(ref, l10n, shown.text)),
            ),
            ...[
              SizedBox(width: spacing.sm),
              AppSquareButton(
                icon: AppIcons.exportConfig,
                label: l10n.shareSaveFile,
                onPressed: () => unawaited(
                  saveTextAsFile(
                    ref,
                    l10n,
                    fileName: payload.fileName,
                    text: payload.fileText,
                  ),
                ),
              ),
            ],
            SizedBox(width: spacing.sm),
            AppSquareButton(
              icon: AppIcons.share,
              label: l10n.shareSend,
              onPressed: _send,
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _send() => ref
      .read(fileExchangeProvider)
      .shareTextFile(
        fileName: widget.payload.fileName,
        text: widget.payload.fileText,
      );
}
