import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../icons/app_icons.dart';
import 'app_reveal.dart';
import 'focus_ring.dart';

/// [caption] is what the folded rows currently say, or the strip's own name
/// when they have nothing short to say. It is read once.
/// The strip owns the gap above it, the upper part of a 48 dp target.
class AppFoldStrip extends StatelessWidget {
  const AppFoldStrip({
    required this.label,
    required this.expanded,
    required this.onToggle,
    required this.child,
    this.caption,
    super.key,
  });

  final String label;

  final String? caption;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final gap = context.spacing.lg;
    final caption = this.caption;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: expanded,
          label: label,
          value: caption == label ? null : caption,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: onToggle,
                child: SizedBox(height: gap),
              ),
              FocusRing(
                borderRadius: BorderRadius.zero,
                child: Material(
                  color: colors.surfaceRaised,
                  child: InkWell(
                    onTap: onToggle,
                    child: SizedBox(
                      height: kMinInteractiveDimension - gap,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (caption != null)
                            Flexible(
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: context.spacing.sm,
                                ),
                                child: ExcludeSemantics(
                                  child: Text(
                                    caption,
                                    style: context.typography.label.copyWith(
                                      color: colors.textMuted,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ),
                          AnimatedRotation(
                            turns: expanded ? 0.5 : 0,
                            duration: context.motion.menu,
                            child: Icon(
                              AppIcons.expand,
                              size: AppIconSize.sm,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        AppReveal(child: expanded ? child : null),
      ],
    );
  }
}
