import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/subscription.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/private_text.dart';

part 'skipped_nodes.g.dart';

/// What the last pasted group left out, until it is shown. Never stored.
@Riverpod(keepAlive: true)
class ImportSkips extends _$ImportSkips {
  @override
  ({String groupId, List<SkippedNode> nodes})? build() => null;

  void leave(String groupId, List<SkippedNode> nodes) =>
      state = nodes.isEmpty ? null : (groupId: groupId, nodes: nodes);

  /// Empty for a group nothing was left out of.
  List<SkippedNode> take(String groupId) {
    final held = state;
    if (held == null || held.groupId != groupId) return const [];
    state = null;
    return held.nodes;
  }
}

/// [SkippedNodes] of a group just pasted, open and closed for good.
class ImportSkipsCard extends StatelessWidget {
  const ImportSkipsCard({
    required this.nodes,
    required this.onClose,
    super.key,
  });

  final List<SkippedNode> nodes;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => AppCard(
    padding: EdgeInsets.zero,
    child: SkippedNodes(
      nodes: nodes,
      managed: false,
      unfolded: true,
      onClose: onClose,
    ),
  );
}

/// The entries left out and why. Folded in a subscription, as the provider's
/// list of exotic lines is secondary.
class SkippedNodes extends ConsumerStatefulWidget {
  const SkippedNodes({
    required this.nodes,
    required this.managed,
    this.unfolded = false,
    this.onClose,
    super.key,
  });

  final List<SkippedNode> nodes;

  /// Of a subscription, whose names have a category of their own.
  final bool managed;
  final bool unfolded;

  /// In place of the fold's arrow.
  final VoidCallback? onClose;

  @override
  ConsumerState<SkippedNodes> createState() => _SkippedNodesState();
}

class _SkippedNodesState extends ConsumerState<SkippedNodes> {
  late bool _open = widget.unfolded;

  PrivacyCategory _privacyOf(SkippedNode node) =>
      InternetAddress.tryParse(node.name) != null
      ? PrivacyCategory.addresses
      : widget.managed
      ? PrivacyCategory.subscriptionServerNames
      : PrivacyCategory.names;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final muted = context.typography.label.copyWith(
      color: colors.textSecondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          expanded: _open,
          child: AppListTile(
            title: l10n.subscriptionSkipped(widget.nodes.length),
            icon: AppIcons.info,
            trailing: switch (widget.onClose) {
              final close? => AppGlyphButton(
                icon: AppIcons.close,
                color: colors.textMuted,
                tooltip: l10n.commonClose,
                onPressed: close,
              ),
              null => Icon(
                _open ? AppIcons.collapse : AppIcons.expand,
                size: AppIconSize.md,
                color: colors.textMuted,
              ),
            },
            onTap: () => setState(() => _open = !_open),
          ),
        ),
        AppReveal(
          child: _open
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final node in widget.nodes)
                      Padding(
                        padding: EdgeInsetsDirectional.only(
                          start: context.spacing.lg,
                          end: context.spacing.lg,
                          bottom: context.spacing.xs,
                        ),
                        child: Text(
                          '${PrivateText.textOf(ref, node.name, _privacyOf(node))}'
                          ' · '
                          '${node.failure?.localized(l10n) ?? node.savedReason}',
                          style: muted,
                        ),
                      ),
                  ],
                )
              : null,
        ),
      ],
    );
  }
}
