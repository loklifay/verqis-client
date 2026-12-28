import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import 'server_row_parts.dart';

/// What a press on a mark of a row tells.
typedef MarkDetail = ({String title, List<String> lines});

class ProtocolChip extends StatelessWidget {
  const ProtocolChip({
    required this.label,
    required this.detail,
    this.width,
    super.key,
  });

  final String label;
  final MarkDetail detail;

  /// Every chip of a column as wide as its widest, or its own width when null.
  final double? width;

  @override
  Widget build(BuildContext context) => DetailedMark(
    detail: detail,
    action: AppLocalizations.of(context).serverProtocolDetailHint,
    child: SizedBox(
      width: width,
      child: ProtocolTagBox(
        label: label,
        trailing: Icon(
          AppIcons.info,
          size: AppIconSize.sm * 0.7,
          color: context.colors.textMuted,
        ),
      ),
    ),
  );
}

/// A mark of a row a press tells in full over it, a hold falls through to the
/// row's menu. [action] names it for a screen reader.
class DetailedMark extends StatefulWidget {
  const DetailedMark({
    required this.detail,
    required this.action,
    required this.child,
    super.key,
  });

  final MarkDetail detail;
  final String action;
  final Widget child;

  @override
  State<DetailedMark> createState() => _DetailedMarkState();
}

class _DetailedMarkState extends State<DetailedMark> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();

  /// Which corner of the mark the bubble hangs from, decided at opening so it
  /// stays on the screen.
  ({Alignment mark, Alignment bubble, Offset gap}) _anchor = (
    mark: Alignment.topLeft,
    bubble: Alignment.bottomLeft,
    gap: Offset.zero,
  );

  void _toggle() {
    if (_portal.isShowing) {
      _portal.hide();
      return;
    }
    final box = context.findRenderObject();
    final screen = MediaQuery.sizeOf(context);
    final gap = context.spacing.xs;
    if (box is RenderBox && box.hasSize) {
      final origin = box.localToGlobal(Offset.zero);
      final rightHalf = origin.dx + box.size.width / 2 > screen.width / 2;
      final below = origin.dy < screen.height / 3;
      final x = rightHalf ? 1.0 : -1.0;
      _anchor = (
        mark: Alignment(x, below ? 1 : -1),
        bubble: Alignment(x, below ? -1 : 1),
        gap: Offset(0, below ? gap : -gap),
      );
    }
    _portal.show();
  }

  @override
  Widget build(BuildContext context) {
    return TapRegion(
      groupId: _link,
      onTapOutside: (_) => _portal.hide(),
      child: CompositedTransformTarget(
        link: _link,
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: (context) => Align(
            alignment: Alignment.topLeft,
            child: CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor: _anchor.mark,
              followerAnchor: _anchor.bubble,
              offset: _anchor.gap,
              child: TapRegion(
                groupId: _link,
                child: _Bubble(detail: widget.detail),
              ),
            ),
          ),
          // Too small for a screen reader's tap, so it is an action of the row there.
          child: Semantics(
            customSemanticsActions: {
              CustomSemanticsAction(label: widget.action): _toggle,
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: _toggle,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.detail});

  final MarkDetail detail;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    return Semantics(
      liveRegion: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width - spacing.lg * 2,
        ),
        child: Material(
          color: colors.surfaceRaised,
          elevation: 6,
          borderRadius: context.radii.mdAll,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: spacing.md,
              vertical: spacing.sm,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  detail.title,
                  style: context.typography.body.copyWith(
                    fontWeight: FontWeight.w600,
                    fontVariations: const [FontVariation('wght', 600)],
                  ),
                ),
                for (final line in detail.lines) ...[
                  SizedBox(height: spacing.xs),
                  Text(
                    line,
                    style: context.typography.label.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
