import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../icons/app_icons.dart';
import 'app_button.dart';

class AppEmptyState extends StatelessWidget {
  const AppEmptyState({
    required this.title,
    this.message,
    this.icon,
    this.actionLabel,
    this.onAction,
    super.key,
  });

  final String title;
  final String? message;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final action = actionLabel;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: spacing.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon ?? AppIcons.info, size: 40, color: colors.textMuted),
          SizedBox(height: spacing.lg),
          Text(
            title,
            style: context.typography.subtitle.copyWith(
              color: colors.textPrimary,
            ),
            textAlign: TextAlign.center,
          ),
          if (message case final text?) ...[
            SizedBox(height: spacing.sm),
            Text(
              text,
              style: context.typography.body.copyWith(
                color: colors.textSecondary,
              ),
              textAlign: TextAlign.center,
            ),
          ],
          if (action != null && onAction != null) ...[
            SizedBox(height: spacing.xl),
            AppButton(label: action, onPressed: onAction),
          ],
        ],
      ),
    );
  }
}
