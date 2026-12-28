import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';

abstract final class SettingTarget {
  /// Per page: an anchor inside a section is rebuilt each time the section opens.
  static final Expando<SettingLink> _shown = Expando<SettingLink>('shown');

  static SettingLink? of(BuildContext context) {
    if (GoRouter.maybeOf(context) == null) return null;
    final id = GoRouterState.of(context).uri.queryParameters[settingParameter];
    return id == null ? null : SettingLink.byId(id);
  }

  static bool inside(BuildContext context, SettingLink link) {
    for (var target = of(context); target != null; target = target.parent) {
      if (target == link) return true;
    }
    return false;
  }

  static bool _claim(BuildContext context, SettingLink link) {
    if (of(context) != link) return false;
    final route = ModalRoute.of(context);
    if (route == null || _shown[route] != null) return false;
    _shown[route] = link;
    return true;
  }
}

/// Scrolled into view and lit briefly when the screen opens for [link].
class SettingAnchor extends StatefulWidget {
  const SettingAnchor({required this.link, required this.child, super.key});

  final SettingLink link;
  final Widget child;

  static final Map<SettingLink, List<_SettingAnchorState>> _mounted = {};

  /// Brings the anchor for [link] on the screen in sight into view and lights
  /// it, as an arrival through the link would. False when there is none.
  static bool reveal(SettingLink link) {
    for (final anchor in (_mounted[link] ?? const []).reversed) {
      if (anchor._inSight) {
        anchor._light();
        return true;
      }
    }
    return false;
  }

  @override
  State<SettingAnchor> createState() => _SettingAnchorState();
}

class _SettingAnchorState extends State<SettingAnchor>
    with SingleTickerProviderStateMixin {
  static const Duration _lit = Duration(milliseconds: 1600);
  static const double _tint = 0.18;

  AnimationController? _glow;
  bool _asked = false;

  bool get _inSight =>
      mounted &&
      TickerMode.valuesOf(context).enabled &&
      (ModalRoute.isCurrentOf(context) ?? true);

  @override
  void initState() {
    super.initState();
    (SettingAnchor._mounted[widget.link] ??= []).add(this);
  }

  void _light() {
    final glow = _glow ??= AnimationController(vsync: this, duration: _lit);
    setState(() => glow.value = 1);
    unawaited(_reveal());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    if (!SettingTarget._claim(context, widget.link)) return;
    _glow = AnimationController(vsync: this, duration: _lit, value: 1);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  @override
  void didUpdateWidget(SettingAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.link == widget.link) return;
    SettingAnchor._mounted[oldWidget.link]?.remove(this);
    (SettingAnchor._mounted[widget.link] ??= []).add(this);
  }

  @override
  void dispose() {
    SettingAnchor._mounted[widget.link]?.remove(this);
    _glow?.dispose();
    super.dispose();
  }

  Future<void> _reveal() async {
    if (!mounted) return;
    final motion = context.motion;
    await Scrollable.ensureVisible(
      context,
      alignment: 0.1,
      duration: motion.screen,
      curve: motion.standard,
    );
    final glow = _glow;
    if (!mounted || glow == null) return;
    await glow.animateTo(
      0,
      curve: motion.isInstant
          ? const Threshold(0.6)
          : const Interval(0.5, 1, curve: Curves.easeOut),
    );
  }

  @override
  Widget build(BuildContext context) {
    final glow = _glow;
    if (glow == null) return widget.child;
    return AnimatedBuilder(
      animation: glow,
      child: widget.child,
      builder: (context, child) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          color: context.colors.accent.withValues(alpha: _tint * glow.value),
          borderRadius: context.radii.lgAll,
        ),
        child: child,
      ),
    );
  }
}
