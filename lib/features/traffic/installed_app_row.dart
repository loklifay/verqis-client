import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/system_channel.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/privacy_providers.dart';
import 'installed_app_icon.dart';

/// The system name shows only where it differs from the label.
class InstalledAppRow extends StatelessWidget {
  const InstalledAppRow({
    required this.app,
    required this.onTap,
    this.subtitlePrivacy,
    this.detail,
    this.trailing,
    this.grip,
    super.key,
  });

  final InstalledApp app;

  /// Null where a menu around the row takes the press.
  final VoidCallback? onTap;

  /// Set where the second line is a program path a rule names.
  final PrivacyCategory? subtitlePrivacy;

  /// Why the row is offered, under everything else.
  final String? detail;

  final Widget? trailing;

  final Widget? grip;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final subtitleStyle = context.typography.label.copyWith(
      color: colors.textMuted,
    );
    final privacy = subtitlePrivacy;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          grip == null ? spacing.md : 0,
          spacing.sm,
          spacing.md,
          spacing.sm,
        ),
        child: Row(
          children: [
            ?grip,
            InstalledAppIcon(
              packageName: app.packageName,
              hasIcon: app.hasIcon,
            ),
            SizedBox(width: spacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    app.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.typography.body,
                  ),
                  if (app.name != null)
                    privacy == null
                        ? Text(
                            app.packageName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: subtitleStyle,
                          )
                        : PrivateText(
                            app.packageName,
                            category: privacy,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: subtitleStyle,
                          ),
                  if (detail case final String detail)
                    Text(detail, style: subtitleStyle),
                ],
              ),
            ),
            if (trailing case final Widget widget) ...[
              SizedBox(width: spacing.sm),
              widget,
            ],
          ],
        ),
      ),
    );
  }
}
