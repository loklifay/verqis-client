import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'app_menu.dart';
import 'focus_ring.dart';

/// A filled round «+» that opens the app's menu under itself, or over itself
/// low in the window. A single item runs on the press itself. Ctrl+N presses
/// it from anywhere on its screen.
class AppCreateButton extends StatefulWidget {
  const AppCreateButton({required this.items, super.key});

  static const double diameter = 48;

  static const SingleActivator shortcut = SingleActivator(
    LogicalKeyboardKey.keyN,
    control: true,
  );

  final List<AppMenuEntry> items;

  @override
  State<AppCreateButton> createState() => _AppCreateButtonState();
}

class _AppCreateButtonState extends State<AppCreateButton> {
  bool _open = false;

  List<AppMenuItem> get _items => [
    for (final entry in widget.items)
      if (entry is AppMenuItem) entry,
  ];

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Every tab keeps its screens mounted, and a dialog over the screen owns
  /// the keyboard: only the disc in sight under no popup answers.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || _open) return false;
    if (!AppCreateButton.shortcut.accepts(event, HardwareKeyboard.instance)) {
      return false;
    }
    if (!mounted || !TickerMode.valuesOf(context).enabled) return false;
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return false;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null && ModalRoute.of(focused) is PopupRoute) return false;
    _press();
    return true;
  }

  void _press() {
    final items = _items;
    if (items case [final only]) {
      if (only.enabled) only.onSelected();
      return;
    }
    unawaited(_unfold());
  }

  Future<void> _unfold() async {
    final anchor = popupRectOf(context);
    if (anchor == null) return;
    final pointer = switch (Theme.of(context).platform) {
      TargetPlatform.windows ||
      TargetPlatform.linux ||
      TargetPlatform.macOS => true,
      _ => false,
    };
    setState(() => _open = true);
    await showAppMenuAt(
      context: context,
      anchor: anchor,
      entries: widget.items,
      numbered: pointer,
      // A few rows under a mouse are not worth dimming the window for.
      barrierColor: pointer ? Colors.transparent : context.colors.scrim,
    );
    if (mounted) setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return switch (_items) {
      [final only] => _Disc(
        label: only.label,
        open: false,
        onTap: only.enabled ? only.onSelected : null,
      ),
      _ => _Disc(label: l10n.commonAdd, open: _open, onTap: _press),
    };
  }
}

class _Disc extends StatelessWidget {
  const _Disc({required this.label, required this.open, required this.onTap});

  final String label;

  /// Turns the «+» into a «×» while the menu is out: the press that closes it
  /// lands where the one that opened it did.
  final bool open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: label,
      child: FocusRing(
        circle: true,
        child: Material(
          color: onTap == null
              ? colors.accent.withValues(alpha: 0.4)
              : colors.accent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox.square(
              dimension: AppCreateButton.diameter,
              child: AnimatedRotation(
                turns: open ? 1 / 8 : 0,
                duration: context.motion.menu,
                curve: context.motion.decelerate,
                child: Icon(
                  AppIcons.create,
                  size: AppIconSize.md,
                  color: colors.onAccent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
