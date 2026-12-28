import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../servers/server_labels.dart';
import 'install_labels.dart';
import 'setup_paths.dart';
import 'setup_providers.dart';

/// Opened by hand only: most people arrive with someone else's configuration.
class IntroScreen extends StatefulWidget {
  const IntroScreen({super.key});

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen> {
  final PageController _pages = PageController();
  final ValueNotifier<int> _page = ValueNotifier<int>(0);

  @override
  void dispose() {
    _pages.dispose();
    _page.dispose();
    super.dispose();
  }

  /// The only way to turn a page with a mouse: a drag does not scroll a page
  /// view on the desktop.
  void _turn(int page) {
    final motion = context.motion;
    // A driven scroll refuses a zero duration.
    if (motion.isInstant) {
      _pages.jumpToPage(page);
      return;
    }
    unawaited(
      _pages.animateToPage(
        page,
        duration: motion.screen,
        curve: motion.standard,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pages = <Widget>[
      _IntroPage(
        icon: AppIcons.connect,
        title: l10n.introAppTitle,
        message: l10n.introAppMessage,
      ),
      _IntroPage(
        icon: AppIcons.server,
        title: l10n.introServerTitle,
        message: l10n.introServerMessage,
      ),
      _IntroPage(
        icon: AppIcons.protocol,
        title: l10n.introProtocolsTitle,
        below: const _Protocols(),
      ),
      _IntroPage(
        icon: AppIcons.install,
        title: l10n.introMachineTitle,
        message: l10n.introMachineMessage,
        below: const SetupPaths(),
      ),
    ];

    return AppScreen(
      title: l10n.screenIntro,
      scrollable: false,
      bottom: _Controls(page: _page, count: pages.length, onTurn: _turn),
      child: PageView(
        controller: _pages,
        onPageChanged: (page) => _page.value = page,
        children: pages,
      ),
    );
  }
}

class _IntroPage extends StatelessWidget {
  const _IntroPage({
    required this.icon,
    required this.title,
    this.message,
    this.below,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    // A page view keeps a neighbour built, and two views cannot share primary.
    return SingleChildScrollView(
      primary: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppEmptyState(icon: icon, title: title, message: message),
          ?below,
        ],
      ),
    );
  }
}

/// The same lines as the setup choice, so the two cannot disagree.
class _Protocols extends StatelessWidget {
  const _Protocols();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final container in installableContainers)
            AppListTile(
              title: protocolName(container.protocol, l10n),
              subtitle: protocolPitch(container.protocol, l10n),
            ),
        ],
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.page,
    required this.count,
    required this.onTurn,
  });

  final ValueListenable<int> page;
  final int count;
  final ValueChanged<int> onTurn;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return ValueListenableBuilder<int>(
      valueListenable: page,
      builder: (context, current, _) => Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: current > 0
                  ? AppButton(
                      label: l10n.introBack,
                      variant: AppButtonVariant.text,
                      onPressed: () => onTurn(current - 1),
                    )
                  : null,
            ),
          ),
          _Dots(current: current, count: count),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: current < count - 1
                  ? AppButton(
                      label: l10n.commonNext,
                      onPressed: () => onTurn(current + 1),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.current, required this.count});

  final int current;
  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;

    return Semantics(
      label: AppLocalizations.of(context).introPosition(current + 1, count),
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < count; index++)
              AnimatedContainer(
                duration: context.motion.listItem,
                margin: EdgeInsets.symmetric(horizontal: spacing.xs / 2),
                width: index == current ? spacing.lg : spacing.sm,
                height: spacing.sm,
                decoration: BoxDecoration(
                  color: index == current ? colors.accent : colors.textMuted,
                  borderRadius: BorderRadius.circular(context.radii.pill),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
