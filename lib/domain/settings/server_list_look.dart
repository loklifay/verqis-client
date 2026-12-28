import 'package:meta/meta.dart';

/// How dense a server row is: two lines with the address, or one.
enum ServerListSkin { standard, compact }

enum PingStyle { bars, figure, mixed }

/// The choices of the server list's look, each with the default a new
/// installation has.
@immutable
final class ServerListLook {
  const ServerListLook({
    this.skin = ServerListSkin.standard,
    this.pingStyle = PingStyle.mixed,
    this.tintedFigure = false,
    this.usageBar = true,
    this.activeCard = false,
    this.jumpToActive = true,
    this.statusDot = true,
    this.dividers = false,
    this.showAddress = true,
    this.byPing = false,
  });

  final ServerListSkin skin;
  final PingStyle pingStyle;

  /// The milliseconds take the colour of their speed instead of staying
  /// quiet. Nothing to tint when the style draws bars alone.
  final bool tintedFigure;

  /// Under a subscription: how much of its traffic is spent.
  final bool usageBar;

  /// The active server repeated above the list.
  final bool activeCard;

  /// Offered while the active server's row is out of sight.
  final bool jumpToActive;

  final bool statusDot;
  final bool dividers;

  /// The standard skin's address beside the protocol, the compact one has
  /// none.
  final bool showAddress;

  /// Fastest first on the list and in the home dropdown, without the grips.
  final bool byPing;

  bool get showsBars => pingStyle != PingStyle.figure;

  bool get showsFigure => pingStyle != PingStyle.bars;

  ServerListLook copyWith({
    ServerListSkin? skin,
    PingStyle? pingStyle,
    bool? tintedFigure,
    bool? usageBar,
    bool? activeCard,
    bool? jumpToActive,
    bool? statusDot,
    bool? dividers,
    bool? showAddress,
    bool? byPing,
  }) => ServerListLook(
    skin: skin ?? this.skin,
    pingStyle: pingStyle ?? this.pingStyle,
    tintedFigure: tintedFigure ?? this.tintedFigure,
    usageBar: usageBar ?? this.usageBar,
    activeCard: activeCard ?? this.activeCard,
    jumpToActive: jumpToActive ?? this.jumpToActive,
    statusDot: statusDot ?? this.statusDot,
    dividers: dividers ?? this.dividers,
    showAddress: showAddress ?? this.showAddress,
    byPing: byPing ?? this.byPing,
  );

  @override
  bool operator ==(Object other) =>
      other is ServerListLook &&
      other.skin == skin &&
      other.pingStyle == pingStyle &&
      other.tintedFigure == tintedFigure &&
      other.usageBar == usageBar &&
      other.activeCard == activeCard &&
      other.jumpToActive == jumpToActive &&
      other.statusDot == statusDot &&
      other.dividers == dividers &&
      other.showAddress == showAddress &&
      other.byPing == byPing;

  @override
  int get hashCode => Object.hash(
    skin,
    pingStyle,
    tintedFigure,
    usageBar,
    activeCard,
    jumpToActive,
    statusDot,
    dividers,
    showAddress,
    byPing,
  );
}
