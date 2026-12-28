import 'package:meta/meta.dart';

import 'server_list_look.dart';

/// How the server dropdown under the ring lays out its rows.
enum HomeListSkin {
  /// Two-line rows under folder rows.
  classic,

  /// One-line rows under thin folder headings.
  dense,

  /// A column of folders beside two-line rows.
  rail,

  /// The rows of the server list, under its own look.
  serverList,

  /// A column of folders beside one-line rows.
  railDense;

  bool get hasRail => this == rail || this == railDense;

  bool get isDense => this == dense || this == railDense;
}

/// Which folders stand open when the dropdown opens.
enum HomeListFolders { active, all, remembered }

enum HomeListHeight { regular, tall }

/// What the dropdown stands on: a lighter plate, the page's own ground, or
/// frosted glass over a blur of the screen.
enum HomeListBacking { raised, flat, glass }

/// The choices of the dropdown's look, one set for every skin. A skin ignores
/// what it does not draw.
@immutable
final class HomeListLook {
  const HomeListLook({
    this.skin = HomeListSkin.classic,
    this.pingStyle = PingStyle.figure,
    this.tintedFigure = false,
    this.folders = HomeListFolders.active,
    this.showAddress = true,
    this.statusDot = true,
    this.protocolColumn = true,
    this.regionChips = true,
    this.height = HomeListHeight.regular,
    this.railLabels = false,
    this.backing = HomeListBacking.raised,
  });

  final HomeListSkin skin;
  final PingStyle pingStyle;
  final bool tintedFigure;
  final HomeListFolders folders;
  final bool showAddress;
  final bool statusDot;

  /// The protocol plates of one-line rows aligned to the widest.
  final bool protocolColumn;

  final bool regionChips;
  final HomeListHeight height;
  final bool railLabels;

  final HomeListBacking backing;

  /// The server list's look draws the rows of [HomeListSkin.serverList].
  bool get ownsRows => skin != HomeListSkin.serverList;

  bool get drawsPing => ownsRows;

  bool get drawsTint => ownsRows && pingStyle != PingStyle.bars;

  bool get drawsFolderRows => !skin.hasRail;

  bool get drawsAddress =>
      skin == HomeListSkin.classic || skin == HomeListSkin.rail;

  bool get drawsStatusDot => drawsAddress;

  bool get drawsProtocolColumn => skin.isDense;

  bool get drawsRailLabels => skin.hasRail;

  HomeListLook copyWith({
    HomeListSkin? skin,
    PingStyle? pingStyle,
    bool? tintedFigure,
    HomeListFolders? folders,
    bool? showAddress,
    bool? statusDot,
    bool? protocolColumn,
    bool? regionChips,
    HomeListHeight? height,
    bool? railLabels,
    HomeListBacking? backing,
  }) => HomeListLook(
    skin: skin ?? this.skin,
    pingStyle: pingStyle ?? this.pingStyle,
    tintedFigure: tintedFigure ?? this.tintedFigure,
    folders: folders ?? this.folders,
    showAddress: showAddress ?? this.showAddress,
    statusDot: statusDot ?? this.statusDot,
    protocolColumn: protocolColumn ?? this.protocolColumn,
    regionChips: regionChips ?? this.regionChips,
    height: height ?? this.height,
    railLabels: railLabels ?? this.railLabels,
    backing: backing ?? this.backing,
  );

  @override
  bool operator ==(Object other) =>
      other is HomeListLook &&
      other.skin == skin &&
      other.pingStyle == pingStyle &&
      other.tintedFigure == tintedFigure &&
      other.folders == folders &&
      other.showAddress == showAddress &&
      other.statusDot == statusDot &&
      other.protocolColumn == protocolColumn &&
      other.regionChips == regionChips &&
      other.height == height &&
      other.railLabels == railLabels &&
      other.backing == backing;

  @override
  int get hashCode => Object.hash(
    skin,
    pingStyle,
    tintedFigure,
    folders,
    showAddress,
    statusDot,
    protocolColumn,
    regionChips,
    height,
    railLabels,
    backing,
  );
}
