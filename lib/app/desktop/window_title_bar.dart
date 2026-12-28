import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/desktop/desktop_window.dart';
import '../../domain/settings/glass_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_surface.dart';
import '../theme/theme_providers.dart';
import '../theme/tokens/tokens.dart';
import 'desktop_providers.dart';
import 'hover_target.dart';

/// Buttons only, the screen already has a title.
class WindowTitleBar extends ConsumerStatefulWidget {
  const WindowTitleBar({super.key});

  static const double height = 38;

  static const Key dragArea = ValueKey<String>('windowTitleBar.dragArea');

  /// A floating panel floats the buttons too, as a pill off the edges.
  static double buttonsWidth(
    BuildContext context,
    WindowButtonsStyle style, {
    required bool floating,
  }) =>
      switch (style) {
        WindowButtonsStyle.dots =>
          2 * context.spacing.md + 3 * _DotButtons.dot + 2 * _DotButtons.gap,
        WindowButtonsStyle.icons =>
          3 * (floating ? _IconButton.pillWidth : _IconButton.size.width),
      } +
      (floating ? 2 * context.spacing.sm : 0);

  @override
  ConsumerState<WindowTitleBar> createState() => _WindowTitleBarState();
}

class _WindowTitleBarState extends ConsumerState<WindowTitleBar> {
  late final DesktopWindow _window = ref.read(desktopWindowProvider);
  StreamSubscription<WindowEvent>? _events;
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    _events = _window.events.listen((event) {
      final maximized = switch (event) {
        WindowEvent.maximized => true,
        WindowEvent.unmaximized => false,
        _ => null,
      };
      if (maximized != null && mounted) {
        setState(() => _maximized = maximized);
      }
    });
    unawaited(_readMaximized());
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    super.dispose();
  }

  Future<void> _readMaximized() async {
    final placement = await _window.placement();
    if (!mounted || placement == null) return;
    setState(() => _maximized = placement.state == WindowState.maximized);
  }

  Future<void> _toggleMaximized() async {
    final placement = await _window.placement();
    if (placement?.state == WindowState.maximized) {
      await _window.unmaximize();
      return;
    }
    await _window.maximize();
  }

  @override
  Widget build(BuildContext context) {
    final placement = ref.watch(windowButtonsPlacementControllerProvider);
    final style = ref.watch(windowButtonsStyleControllerProvider);
    final floating = ref.watch(panelFrameControllerProvider).floating;
    final spacing = context.spacing;
    final row = _WindowButtons(
      style: style,
      placement: placement,
      floating: floating,
      maximized: _maximized,
      onMinimize: () => unawaited(_window.minimize()),
      onToggleMaximized: () => unawaited(_toggleMaximized()),
      onClose: () => unawaited(closeWindow(ref)),
    );
    final buttons = floating
        ? Padding(
            padding: EdgeInsets.symmetric(
              horizontal: spacing.sm,
              vertical: _IconButton.pillInset,
            ),
            child: AppSurface(
              color: context.colors.surfaceRaised,
              borderRadius: context.radii.pillAll,
              floating: true,
              part: GlassPart.bars,
              child: row,
            ),
          )
        : row;

    // Outside the buttons, or the double-tap recogniser delays every click.
    final empty = Expanded(
      child: GestureDetector(
        key: WindowTitleBar.dragArea,
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => unawaited(_window.startDragging()),
        onDoubleTap: () => unawaited(_toggleMaximized()),
        child: const SizedBox.expand(),
      ),
    );

    // Transparent: full-height sheets pass under the caption.
    return SizedBox(
      height: WindowTitleBar.height,
      child: Row(
        children: placement == WindowButtonsPlacement.left
            ? [buttons, empty]
            : [empty, buttons],
      ),
    );
  }
}

/// Adds the caption height to the top padding, which `SafeArea` keeps clear.
/// A surface the buttons do not cover takes it back with [removeFrom].
class WindowCaptionScope extends StatelessWidget {
  const WindowCaptionScope({
    required this.buttonsOnLeft,
    required this.buttonsWidth,
    required this.child,
    super.key,
  });

  final bool buttonsOnLeft;
  final double buttonsWidth;
  final Widget child;

  /// Null where the window has no caption of its own.
  static WindowCaptionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CaptionScope>()?.caption;

  static Widget removeFrom({
    required BuildContext context,
    required Widget child,
  }) {
    if (maybeOf(context) == null) return child;
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(
          top: math.max(0.0, media.padding.top - WindowTitleBar.height),
        ),
      ),
      child: child,
    );
  }

  bool buttonsAtStart(TextDirection direction) =>
      buttonsOnLeft == (direction == TextDirection.ltr);

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(
          top: media.padding.top + WindowTitleBar.height,
        ),
      ),
      child: _CaptionScope(caption: this, child: child),
    );
  }
}

class _CaptionScope extends InheritedWidget {
  const _CaptionScope({required this.caption, required super.child});

  final WindowCaptionScope caption;

  @override
  bool updateShouldNotify(_CaptionScope oldWidget) =>
      caption.buttonsOnLeft != oldWidget.caption.buttonsOnLeft ||
      caption.buttonsWidth != oldWidget.caption.buttonsWidth;
}

/// With Shift held or [quit] set, quits instead of hiding to the tray.
/// The shell reads the intent off a flag: the close goes through the system.
Future<void> closeWindow(WidgetRef ref, {bool quit = false}) async {
  if (quit || HardwareKeyboard.instance.isShiftPressed) {
    ref.read(quitOnCloseControllerProvider.notifier).request();
  }
  await ref.read(desktopWindowProvider).close();
}

/// The order follows the placement: close first on the left, last on the
/// right.
class _WindowButtons extends StatelessWidget {
  const _WindowButtons({
    required this.style,
    required this.placement,
    required this.floating,
    required this.maximized,
    required this.onMinimize,
    required this.onToggleMaximized,
    required this.onClose,
  });

  final WindowButtonsStyle style;
  final WindowButtonsPlacement placement;
  final bool floating;
  final bool maximized;
  final VoidCallback onMinimize;
  final VoidCallback onToggleMaximized;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final close = _WindowButtonSpec(
      kind: _WindowButtonKind.close,
      tooltip: l10n.windowClose,
      onPressed: onClose,
    );
    final minimize = _WindowButtonSpec(
      kind: _WindowButtonKind.minimize,
      tooltip: l10n.windowMinimize,
      onPressed: onMinimize,
    );
    final zoom = _WindowButtonSpec(
      kind: maximized ? _WindowButtonKind.restore : _WindowButtonKind.maximize,
      tooltip: maximized ? l10n.windowRestore : l10n.windowMaximize,
      onPressed: onToggleMaximized,
    );
    final specs = placement == WindowButtonsPlacement.left
        ? [close, minimize, zoom]
        : [minimize, zoom, close];

    return switch (style) {
      WindowButtonsStyle.dots => _DotButtons(specs: specs),
      WindowButtonsStyle.icons => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final spec in specs) _IconButton(spec: spec, inPill: floating),
        ],
      ),
    };
  }
}

enum _WindowButtonKind { close, minimize, maximize, restore }

@immutable
class _WindowButtonSpec {
  const _WindowButtonSpec({
    required this.kind,
    required this.tooltip,
    required this.onPressed,
  });

  final _WindowButtonKind kind;
  final String tooltip;
  final VoidCallback onPressed;

  IconData get icon => switch (kind) {
    _WindowButtonKind.close => AppIcons.windowClose,
    _WindowButtonKind.minimize => AppIcons.windowMinimize,
    _WindowButtonKind.maximize => AppIcons.windowMaximize,
    _WindowButtonKind.restore => AppIcons.windowRestore,
  };

  /// Theme-independent: a borrowed convention.
  Color get dot => switch (kind) {
    _WindowButtonKind.close => const Color(0xFFFF5F57),
    _WindowButtonKind.minimize => const Color(0xFFFEBC2E),
    _WindowButtonKind.maximize ||
    _WindowButtonKind.restore => const Color(0xFF28C840),
  };
}

/// No tooltips: in the window's top row one opens under the pointer and
/// flickers.
class _DotButtons extends StatefulWidget {
  const _DotButtons({required this.specs});

  static const double dot = 13;
  static const double gap = 8;

  final List<_WindowButtonSpec> specs;

  @override
  State<_DotButtons> createState() => _DotButtonsState();
}

class _DotButtonsState extends State<_DotButtons> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: context.spacing.md),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final spec in widget.specs)
            Padding(
              padding: EdgeInsetsDirectional.only(
                end: spec == widget.specs.last ? 0 : _DotButtons.gap,
              ),
              child: Semantics(
                button: true,
                label: spec.tooltip,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: spec.onPressed,
                    child: Container(
                      width: _DotButtons.dot,
                      height: _DotButtons.dot,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: spec.dot,
                      ),
                      child: AnimatedOpacity(
                        opacity: _hovered ? 1 : 0,
                        duration: context.motion.listItem,
                        child: Icon(
                          spec.icon,
                          size: 9,
                          color: const Color(0xCC000000),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _IconButton extends StatelessWidget {
  const _IconButton({required this.spec, required this.inPill});

  static const Size size = Size(46, WindowTitleBar.height);

  static const double pillWidth = 40;

  /// Above and below the pill.
  static const double pillInset = 4;

  final _WindowButtonSpec spec;
  final bool inPill;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final closing = spec.kind == _WindowButtonKind.close;

    return Semantics(
      button: true,
      label: spec.tooltip,
      child: HoverTarget(
        focusable: false,
        onPressed: spec.onPressed,
        builder: (context, hovered) => Container(
          width: inPill ? _IconButton.pillWidth : _IconButton.size.width,
          height: inPill
              ? _IconButton.size.height - 2 * _IconButton.pillInset
              : _IconButton.size.height,
          color: !hovered
              ? Colors.transparent
              : (closing ? colors.danger : colors.surfaceRaised),
          alignment: Alignment.center,
          child: Icon(
            spec.icon,
            size: AppIconSize.sm,
            color: hovered && closing ? colors.onAccent : colors.textSecondary,
          ),
        ),
      ),
    );
  }
}
