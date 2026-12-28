import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../features/settings/privacy_providers.dart';
import '../icons/app_icons.dart';
import 'app_bleed.dart';
import 'app_menu.dart';
import 'app_modal.dart';
import 'private_text.dart';
import 'text_measure.dart';
import 'focus_ring.dart';

class AppListTile extends StatelessWidget {
  const AppListTile({
    required this.title,
    this.subtitle,
    this.icon,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.danger = false,
    this.titlePrivacy,
    this.subtitlePrivacy,
    this.subtitleMark,
    this.monospace = false,
    this.flush = false,
    this.oneLine = false,
    super.key,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;

  /// For a [title] that is an address.
  final bool monospace;

  /// Takes the place of [icon] when the mark is a picture.
  final Widget? leading;

  /// Before the subtitle, on its line: the row keeps its height.
  final Widget? subtitleMark;

  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool danger;

  /// Null means the text says nothing worth covering.
  final PrivacyCategory? titlePrivacy;
  final PrivacyCategory? subtitlePrivacy;

  /// Among other content inset by `spacing.lg`, such as fields on a card or a
  /// form in a sheet: the row reaches out across that inset, so its text
  /// stands on the line of the rest.
  final bool flush;

  /// The title cut short on one line, for rows laid out at [heightOf].
  final bool oneLine;

  /// A title-only row's height with text scaling, for laying out such rows
  /// without building one, as the folded navigation panel does.
  static double heightOf(BuildContext context) => math.max(
    kMinInteractiveDimension,
    math.max(lineHeightOf(context, context.typography.body), AppIconSize.md) +
        context.spacing.md * 2,
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final foreground = danger
        ? colors.danger
        : (selected ? colors.accentText : colors.textPrimary);
    final titleStyle = (monospace ? typography.mono : typography.body).copyWith(
      color: foreground,
    );
    final subtitleText = subtitle;
    final trailingWidget = trailing;
    final leadingWidget =
        leading ??
        (icon == null
            ? null
            : Icon(icon, size: AppIconSize.md, color: foreground));

    final row = Material(
      color: Colors.transparent,
      child: FocusRing(
        child: InkWell(
          onTap: _anchored(context, onTap),
          onLongPress: _anchored(context, onLongPress),
          borderRadius: context.radii.mdAll,
          child: Container(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            alignment: AlignmentDirectional.centerStart,
            padding: EdgeInsets.symmetric(
              horizontal: spacing.lg,
              vertical: spacing.md,
            ),
            child: Row(
              children: [
                if (leadingWidget != null) ...[
                  leadingWidget,
                  SizedBox(width: spacing.md),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      switch (titlePrivacy) {
                        final PrivacyCategory category => PrivateText(
                          title,
                          category: category,
                          style: titleStyle,
                        ),
                        null => Text(
                          title,
                          style: titleStyle,
                          maxLines: oneLine ? 1 : null,
                          overflow: oneLine ? TextOverflow.ellipsis : null,
                        ),
                      },
                      if (subtitleText != null)
                        _Subtitle(
                          mark: subtitleMark,
                          child: switch (subtitlePrivacy) {
                            final PrivacyCategory category => PrivateText(
                              subtitleText,
                              category: category,
                              style: typography.label.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                            null => Text(
                              subtitleText,
                              style: typography.label.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          },
                        ),
                    ],
                  ),
                ),
                if (trailingWidget != null) ...[
                  SizedBox(width: spacing.md),
                  trailingWidget,
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return flush ? AppBleed(extent: spacing.lg, child: row) : row;
  }
}

class _Subtitle extends StatelessWidget {
  const _Subtitle({required this.mark, required this.child});

  final Widget? mark;
  final Widget child;

  @override
  Widget build(BuildContext context) => switch (mark) {
    null => child,
    final mark => Row(
      children: [
        mark,
        SizedBox(width: context.spacing.xs),
        Flexible(child: child),
      ],
    ),
  };
}

/// The chevron follows the text direction.
class AppNavigationTile extends StatelessWidget {
  const AppNavigationTile({
    required this.title,
    required this.onTap,
    this.subtitle,
    this.icon,
    this.leading,
    this.titlePrivacy,
    this.subtitlePrivacy,
    this.subtitleMark,
    this.mark,
    this.selected = false,
    this.flush = false,
    super.key,
  });

  final String title;
  final VoidCallback onTap;

  /// The screen this row opens stands beside its list.
  final bool selected;
  final String? subtitle;
  final IconData? icon;

  /// Takes the place of [icon] when the mark is a picture.
  final Widget? leading;

  /// Here too, so a navigation row showing an address is not left uncovered.
  final PrivacyCategory? titlePrivacy;
  final PrivacyCategory? subtitlePrivacy;

  final Widget? subtitleMark;

  /// Takes the chevron's place, for a state that outweighs the way in.
  final Widget? mark;

  /// As [AppListTile.flush].
  final bool flush;

  @override
  Widget build(BuildContext context) => AppListTile(
    title: title,
    subtitle: subtitle,
    titlePrivacy: titlePrivacy,
    subtitlePrivacy: subtitlePrivacy,
    subtitleMark: subtitleMark,
    icon: icon,
    leading: leading,
    onTap: onTap,
    selected: selected,
    flush: flush,
    trailing:
        mark ??
        Icon(
          AppIcons.forwardOf(Directionality.of(context)),
          size: AppIconSize.md,
          color: context.colors.textMuted,
        ),
  );
}

/// A row whose only action is choosing from [entries], as the chevron shows.
class AppMenuTile extends StatelessWidget {
  const AppMenuTile({
    required this.title,
    required this.entries,
    this.subtitle,
    this.icon,
    this.subtitlePrivacy,
    super.key,
  });

  final String title;
  final List<AppMenuEntry> entries;
  final String? subtitle;
  final IconData? icon;
  final PrivacyCategory? subtitlePrivacy;

  @override
  Widget build(BuildContext context) => AppMenuAnchor(
    entries: entries,
    opensOnTap: true,
    child: AppListTile(
      title: title,
      subtitle: subtitle,
      subtitlePrivacy: subtitlePrivacy,
      icon: icon,
      trailing: Icon(
        AppIcons.expand,
        size: AppIconSize.md,
        color: context.colors.textMuted,
      ),
    ),
  );
}

/// A modal the press opens can stand under the row.
VoidCallback? _anchored(BuildContext row, VoidCallback? action) =>
    action == null
    ? null
    : () {
        ModalAnchors.note(row);
        action();
      };
