import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/licenses/third_party_notices.dart';
import '../../data/share/file_exchange.dart';
import '../../data/share/share_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';

/// The pub packages Flutter collects into `NOTICES`, and the components
/// `tool/build_licenses.dart` writes into the asset beside it.
class LicensesScreen extends ConsumerWidget {
  const LicensesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final document = ref.watch(licenseDocumentProvider);

    return AppScreen(
      title: l10n.screenLicences,
      actions: [
        if (document case AsyncData(value: final lines) when lines.isNotEmpty)
          AppScreenAction(
            icon: AppIcons.exportConfig,
            tooltip: l10n.commonSaveToFile,
            onPressed: () => unawaited(_save(context, ref, l10n, lines)),
          ),
      ],
      edgeToEdge: (context, column, end) => switch (document) {
        AsyncData(value: final lines) when lines.isNotEmpty => SelectionArea(
          child: ListView.builder(
            padding: column + end + EdgeInsets.only(bottom: spacing.xl),
            itemCount: lines.length,
            itemBuilder: (context, index) => _Line(
              line: lines[index],
              opens: index > 0 && lines[index - 1] is LicenseHeading,
              closes:
                  index == lines.length - 1 ||
                  lines[index + 1] is LicenseHeading,
            ),
          ),
        ),
        AsyncLoading() => const AppBusy(),
        _ => Padding(
          padding: column + end,
          child: AppEmptyState(
            icon: AppIcons.error,
            title: l10n.licencesFailedTitle,
            message: l10n.licencesFailedMessage,
          ),
        ),
      },
    );
  }
}

/// A licence is a group: its components named above, its text on a card.
/// The list builds lazily, so each paragraph draws its own slice of the card
/// and rounds the ends it closes.
class _Line extends StatelessWidget {
  const _Line({required this.line, required this.opens, required this.closes});

  /// The registry counts indent levels, not pixels.
  static const double indentStep = 16;

  final LicenseLine line;
  final bool opens;
  final bool closes;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final radius = context.radii.lg;

    return switch (line) {
      LicenseHeading(:final components) => AppSectionHeader(
        title: components.join('\n'),
      ),
      LicenseBody(:final paragraph) => DecoratedBox(
        decoration: BoxDecoration(
          color: context.colors.surface,
          borderRadius: BorderRadius.vertical(
            top: opens ? Radius.circular(radius) : Radius.zero,
            bottom: closes ? Radius.circular(radius) : Radius.zero,
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            spacing.lg,
            opens ? spacing.lg : 0,
            spacing.lg,
            closes ? spacing.md : 0,
          ),
          child: _Paragraph(paragraph: paragraph),
        ),
      ),
    };
  }
}

class _Paragraph extends StatelessWidget {
  const _Paragraph({required this.paragraph});

  final LicenseParagraph paragraph;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final centered = paragraph.indent == LicenseParagraph.centeredIndent;

    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: centered ? 0 : _Line.indentStep * paragraph.indent,
        bottom: spacing.sm,
      ),
      child: Text(
        paragraph.text,
        style: context.typography.mono.copyWith(color: colors.textSecondary),
        textAlign: centered ? TextAlign.center : TextAlign.start,
      ),
    );
  }
}

/// GPL asks for the licence to travel with the program, and on Android there is
/// no file beside it.
Future<void> _save(
  BuildContext context,
  WidgetRef ref,
  AppLocalizations l10n,
  List<LicenseLine> lines,
) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final exchange = ref.read(fileExchangeProvider);

  // About two megabytes: joining it on the UI isolate drops a frame.
  final text = await Isolate.run(() => renderLicenseDocument(lines));

  final saved = await exchange.saveTextFile(
    fileName: licenseFileName,
    text: text,
  );
  final message = savedMessage(toasts, l10n, saved, l10n.licencesSaved);
  if (message != null && context.mounted) toasts.success(message);
}
