import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../features/settings/privacy_providers.dart';
import '../icons/app_icons.dart';
import 'app_even_row.dart';
import 'app_hold_button.dart';
import 'message_kind.dart';
import 'private_text.dart';

/// A block tinted by its kind, for what needs attention or action. A note that
/// only explains is an `AppHint`.
class AppBanner extends StatelessWidget {
  const AppBanner({
    required this.kind,
    required this.message,
    this.title,
    this.detail,
    this.detailPrivacy,
    this.action,
    this.hold,
    this.icon,
    super.key,
  }) : assert(action == null || hold == null, 'One action');

  final AppMessageKind kind;
  final String message;
  final String? title;

  /// Values under the message, such as addresses, covered by
  /// [detailPrivacy] while the message stays readable.
  final String? detail;
  final PrivacyCategory? detailPrivacy;
  final Widget? action;

  /// In place of [action] for what cannot be taken back. It stands under the
  /// message at its width, with the hint it shows when let go too early.
  final AppHoldButton? hold;

  /// In place of the kind's glyph.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final trailing = action;
    final held = hold;
    final large = isLargeText(context);
    if (held != null) {
      return _BannerBody(
        tone: kind.color(context.colors),
        icon: icon ?? kind.icon,
        headline: title,
        message: message,
        detail: detail,
        detailPrivacy: detailPrivacy,
        trailing: held,
        stacked: true,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) => _BannerBody(
        tone: kind.color(context.colors),
        icon: icon ?? kind.icon,
        headline: title,
        message: message,
        detail: detail,
        detailPrivacy: detailPrivacy,
        trailing: trailing,
        stacked:
            trailing != null && (large || constraints.maxWidth < _stackBelow),
      ),
    );
  }
}

/// Narrower than this, a button beside the text leaves it a column of three
/// words.
const double _stackBelow = 420;

class _BannerBody extends StatelessWidget {
  const _BannerBody({
    required this.tone,
    required this.icon,
    required this.headline,
    required this.message,
    required this.detail,
    required this.detailPrivacy,
    required this.trailing,
    required this.stacked,
  });

  final Color tone;
  final IconData icon;
  final String? headline;
  final String message;
  final String? detail;
  final PrivacyCategory? detailPrivacy;
  final Widget? trailing;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final headlineText = headline;
    final button = trailing;
    final values = detail;
    final style = typography.label.copyWith(color: colors.textSecondary);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.wash(tone),
        borderRadius: context.radii.lgAll,
      ),
      child: Padding(
        padding: EdgeInsets.all(spacing.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: AppIconSize.md, color: tone),
            SizedBox(width: spacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (headlineText != null) ...[
                    Text(
                      headlineText,
                      style: typography.body.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                    SizedBox(height: spacing.xs),
                  ],
                  Text(message, style: style),
                  if (values != null) ...[
                    SizedBox(height: spacing.sm),
                    PrivateText(values, category: detailPrivacy, style: style),
                  ],
                  if (stacked && button != null) ...[
                    SizedBox(height: spacing.md),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: button,
                    ),
                  ],
                ],
              ),
            ),
            if (button != null && !stacked) ...[
              SizedBox(width: spacing.md),
              button,
            ],
          ],
        ),
      ),
    );
  }
}
