import 'package:material_ui/material_ui.dart';

@immutable
final class AppMotion extends ThemeExtension<AppMotion> {
  const AppMotion({
    this.screen = const Duration(milliseconds: 300),
    this.sheet = const Duration(milliseconds: 250),
    this.connect = const Duration(milliseconds: 300),
    this.engage = const Duration(milliseconds: 400),
    this.pulse = const Duration(milliseconds: 1200),
    this.listItem = const Duration(milliseconds: 120),
    this.listStagger = const Duration(milliseconds: 40),
    this.theme = const Duration(milliseconds: 250),
    this.reveal = const Duration(milliseconds: 550),
    this.toast = const Duration(milliseconds: 200),
    this.menu = const Duration(milliseconds: 200),
    this.press = const Duration(milliseconds: 100),
    this.select = const Duration(milliseconds: 300),
    this.flow = const Duration(milliseconds: 480),
    this.reorder = const Duration(milliseconds: 200),
    this.standard = Curves.easeInOutCubic,
    this.decelerate = Curves.easeOutCubic,
    this.emphasized = Curves.easeOutBack,
  });

  static const AppMotion instant = AppMotion(
    screen: Duration.zero,
    sheet: Duration.zero,
    connect: Duration.zero,
    engage: Duration.zero,
    pulse: Duration.zero,
    listItem: Duration.zero,
    listStagger: Duration.zero,
    theme: Duration.zero,
    reveal: Duration.zero,
    toast: Duration.zero,
    menu: Duration.zero,
    press: Duration.zero,
    select: Duration.zero,
    flow: Duration.zero,
    reorder: Duration.zero,
    standard: Curves.linear,
    decelerate: Curves.linear,
    emphasized: Curves.linear,
  );

  final Duration screen;
  final Duration sheet;
  final Duration connect;

  final Duration engage;
  final Duration pulse;
  final Duration listItem;
  final Duration listStagger;
  final Duration theme;

  /// A new theme spreading from what chose it.
  final Duration reveal;

  final Duration toast;
  final Duration menu;

  /// A surface giving way under a finger.
  final Duration press;

  /// A selection moving to what was chosen.
  final Duration select;

  /// A chosen fill pouring over into the next choice: longer than [select],
  /// or the stretch is never seen.
  final Duration flow;

  /// Rows parting where a dragged one would land.
  final Duration reorder;

  final Curve standard;
  final Curve decelerate;
  final Curve emphasized;

  bool get isInstant => screen == Duration.zero;

  @override
  AppMotion copyWith() => this;

  @override
  AppMotion lerp(AppMotion? other, double t) =>
      t < 0.5 ? this : (other ?? this);
}
