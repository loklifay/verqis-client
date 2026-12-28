import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/privacy.dart';
import '../icons/app_icons.dart';
import 'app_stage.dart';
import 'private_text.dart';

class AppStepLine {
  const AppStepLine(this.text, {this.privacy});

  final String text;
  final PrivacyCategory? privacy;
}

/// One step of a check: its name and how it stands. The first of [lines] says
/// it, the rest unfolds under it, and what is covered stands apart below.
class AppStepRow extends StatelessWidget {
  const AppStepRow({
    required this.title,
    required this.lines,
    this.tone = AppStatusTone.neutral,
    this.compact = false,
    super.key,
  });

  final String title;
  final List<AppStepLine> lines;
  final AppStatusTone tone;

  /// Without the room a line that unfolds is given to be pressed.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final typography = context.typography;
    final open = [
      for (final line in lines.skip(1))
        if (line.privacy == null) line.text,
    ];
    final covered = [
      for (final line in lines.skip(1))
        if (line.privacy case final PrivacyCategory category)
          (text: line.text, category: category),
    ];
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: spacing.lg,
        vertical: spacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: typography.body),
          if (compact) SizedBox(height: spacing.xs),
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: compact ? 0 : kMinInteractiveDimension,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              heightFactor: 1,
              child: AppStatusLine(
                text: lines.firstOrNull?.text ?? '',
                tone: tone,
                details: open.isEmpty ? null : open.join('\n'),
              ),
            ),
          ),
          for (final line in covered)
            Padding(
              padding: EdgeInsetsDirectional.only(
                start: AppIconSize.sm + spacing.sm,
                top: spacing.xs,
              ),
              child: PrivateText(
                line.text,
                category: line.category,
                style: typography.label.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
