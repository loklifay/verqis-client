import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../icons/app_icons.dart';
import 'app_card.dart';
import 'app_reveal.dart';
import 'focus_ring.dart';

/// A row on a card that unfolds what it names. Subtitled with what is set, so
/// the folded section stays readable while closed.
class AppExpandableSection extends StatelessWidget {
  const AppExpandableSection({
    required this.id,
    required this.title,
    required this.expanded,
    required this.onToggle,
    required this.child,
    this.subtitle,
    this.icon,
    this.leading,
    this.summary,
    this.detached = false,
    super.key,
  }) : assert(
         icon != null || leading != null,
         'a section is named by an icon or shows one',
       );

  final String id;
  final IconData? icon;

  /// A picture where the icon would stand.
  final Widget? leading;
  final String title;
  final String? subtitle;
  final bool expanded;
  final void Function(String id) onToggle;
  final Widget child;

  /// Under the subtitle, always shown.
  final Widget? summary;

  /// The child unfolds under the card, for groups that stand on
  /// cards of their own.
  final bool detached;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final heading = _Heading(
      icon: icon,
      leading: leading,
      title: title,
      subtitle: subtitle,
      summary: summary,
      expanded: expanded,
      onTap: () => onToggle(id),
    );

    if (detached) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppCard(padding: EdgeInsets.zero, child: heading),
          AppReveal(
            child: expanded
                ? Padding(
                    padding: EdgeInsets.only(top: spacing.lg),
                    child: child,
                  )
                : null,
          ),
        ],
      );
    }
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          heading,
          AppReveal(
            child: expanded
                ? Padding(
                    padding: EdgeInsets.fromLTRB(
                      spacing.lg,
                      0,
                      spacing.lg,
                      spacing.lg,
                    ),
                    child: child,
                  )
                : null,
          ),
        ],
      ),
    );
  }
}

/// Set as a list row, so a section reads like the rows around it.
class _Heading extends StatelessWidget {
  const _Heading({
    required this.title,
    required this.subtitle,
    required this.expanded,
    required this.onTap,
    this.icon,
    this.leading,
    this.summary,
  });

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? summary;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final note = subtitle;
    final extra = summary;

    return Semantics(
      button: true,
      expanded: expanded,
      child: Material(
        color: Colors.transparent,
        child: FocusRing(
          child: InkWell(
            onTap: onTap,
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
                  leading ??
                      Icon(
                        icon,
                        size: AppIconSize.md,
                        color: colors.textPrimary,
                      ),
                  SizedBox(width: spacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: typography.body.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                        if (note != null)
                          Text(
                            note,
                            style: typography.label.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        if (extra != null)
                          Padding(
                            padding: EdgeInsets.only(top: spacing.xs),
                            child: extra,
                          ),
                      ],
                    ),
                  ),
                  SizedBox(width: spacing.md),
                  Icon(
                    expanded ? AppIcons.collapse : AppIcons.expand,
                    size: AppIconSize.md,
                    color: colors.textMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
