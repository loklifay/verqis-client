import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/privacy.dart';
import 'private_text.dart';

/// What was and what comes, a tinted line each. Either may be missing.
class AppChange extends StatelessWidget {
  const AppChange({this.was, this.now, this.privacy, super.key});

  final String? was;
  final String? now;
  final PrivacyCategory? privacy;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ClipRRect(
      borderRadius: context.radii.smAll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (was case final text?)
            _Line(mark: '-', text: text, tone: colors.danger, privacy: privacy),
          if (now case final text?)
            _Line(
              mark: '+',
              text: text,
              tone: colors.success,
              privacy: privacy,
            ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.mark,
    required this.text,
    required this.tone,
    required this.privacy,
  });

  static const double _markWidth = 16;

  final String mark;
  final String text;
  final Color tone;
  final PrivacyCategory? privacy;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.colors.wash(tone),
    child: Padding(
      padding: EdgeInsets.symmetric(
        horizontal: context.spacing.sm,
        vertical: context.spacing.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _markWidth,
            child: Text(
              mark,
              style: context.typography.mono.copyWith(color: tone),
            ),
          ),
          Expanded(
            child: PrivateText(
              text,
              category: privacy,
              style: context.typography.label.copyWith(
                color: context.colors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
