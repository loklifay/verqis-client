import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/port_forwarding.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/port_lease.dart';
import '../../domain/settings/settings_tiles_skin.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/byte_rate.dart';
import '../../shared/format/session_duration.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_pressable.dart';
import '../../shared/widgets/chosen_row.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/text_measure.dart';
import '../home/connection_providers.dart';
import '../ports/port_mapper_providers.dart';
import '../servers/liveness_marks.dart';
import '../servers/server_labels.dart';
import '../servers/servers_providers.dart';
import 'setting_registry.dart';
import 'settings_tile.dart';

/// A setting by the way to it, a screen by what it holds.
String settingWhere(SettingLink link, AppLocalizations l10n) =>
    switch (link.ancestors) {
      [] => link.labels(l10n).description ?? '',
      final ancestors => [
        for (final ancestor in ancestors) ancestor.labels(l10n).title,
      ].join(' › '),
    };

/// Of one grid row under [skin], so the tallest of its faces fits at the
/// present text scale. A tile of all columns takes two.
double settingsTileRowHeight(BuildContext context, SettingsTilesSkin skin) {
  final spacing = context.spacing;
  final typography = context.typography;
  double line(TextStyle style) => lineHeightOf(context, style);
  final label = line(typography.label);
  final body = line(typography.body);
  final caption = line(typography.label.copyWith(height: _captionHeight));
  final reading = math.max(label, AppIconSize.sm);
  double small(double mark) => spacing.md * 2 + mark + spacing.xs + caption * 2;
  final heights = switch (skin) {
    SettingsTilesSkin.tone ||
    SettingsTilesSkin.chosen ||
    SettingsTilesSkin.panel => [
      spacing.md * 2 + math.max(AppIconSize.md, body) + label + reading,
      small(AppIconSize.md),
    ],
    SettingsTilesSkin.disc => [
      spacing.md * 2 + math.max(_disc, body + reading),
      small(_smallMark),
    ],
    SettingsTilesSkin.figures => [
      spacing.md * 2 + label + spacing.xs + line(_figureStyle(context)),
      small(AppIconSize.md),
    ],
    SettingsTilesSkin.icons => [
      spacing.sm * 2 + _square + spacing.xs + _iconCaptionLines(context),
    ],
    SettingsTilesSkin.wells => [
      spacing.sm * 3 + label + line(typography.subtitle) + spacing.xs * 2,
      small(_smallMark),
    ],
  };
  return heights.reduce(math.max).ceilToDouble();
}

const double _captionHeight = 1.15;
const double _disc = 36;
const double _smallMark = 28;
const double _square = 48;

double _iconCaptionLines(BuildContext context) =>
    lineHeightOf(context, _iconCaptionStyle(context)) * 2;

TextStyle _iconCaptionStyle(BuildContext context) =>
    context.typography.label.copyWith(fontSize: 11, height: 1.1);

TextStyle _figureStyle(BuildContext context) => context.typography.title
    .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

TextStyle _semibold(TextStyle style) => style.copyWith(
  fontWeight: FontWeight.w600,
  fontVariations: const [FontVariation('wght', 600)],
);

/// A pinned tile as [skin] draws it. The tile around it decides what a tap
/// does, and what [on] is.
class SettingsTileFace extends StatelessWidget {
  const SettingsTileFace({
    required this.skin,
    required this.tile,
    required this.icon,
    required this.title,
    required this.on,
    required this.grounded,
    this.onTap,
    this.onLongPress,
    super.key,
  });

  final SettingsTilesSkin skin;
  final SettingsTile tile;
  final IconData icon;
  final String title;

  /// Null for a tile with nothing to switch.
  final bool? on;

  /// Whether a skin whose tiles have no ground draws one, as while edited.
  final bool grounded;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final lit = on ?? false;
    final small = tile.size == SettingsTileSize.small;
    final face = _Face(
      tile: tile,
      icon: icon,
      title: title,
      on: on,
      skin: skin,
    );
    final padding = EdgeInsets.all(switch (skin) {
      SettingsTilesSkin.icons => spacing.sm,
      SettingsTilesSkin.wells when !small => spacing.sm,
      _ => spacing.md,
    });
    final content = Padding(
      padding: padding,
      child: SizedBox.expand(child: face),
    );
    final radius = context.radii.lgAll;
    Widget pressable(Color? ground) => AppPressable(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: radius,
      color: ground,
      child: content,
    );
    final card = AppCard(
      onTap: onTap,
      onLongPress: onLongPress,
      padding: padding,
      child: SizedBox.expand(child: face),
    );
    if (skin.groundless && grounded) return card;
    return switch (skin) {
      SettingsTilesSkin.tone => pressable(
        lit
            ? colors.accentText.withValues(alpha: colors.isDark ? 0.18 : 0.12)
            : colors.inset,
      ),
      SettingsTilesSkin.chosen when lit => ChosenRow(
        on: true,
        ground: colors.surfaceRaised,
        child: pressable(null),
      ),
      SettingsTilesSkin.icons || SettingsTilesSkin.panel => pressable(null),
      _ => card,
    };
  }
}

class _Face extends StatelessWidget {
  const _Face({
    required this.tile,
    required this.icon,
    required this.title,
    required this.on,
    required this.skin,
  });

  final SettingsTile tile;
  final IconData icon;
  final String title;
  final bool? on;
  final SettingsTilesSkin skin;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final lit = on ?? false;
    return switch (skin) {
      SettingsTilesSkin.tone => _ClassicFace(
        tile: tile,
        icon: icon,
        title: title,
        on: on,
        ink: lit ? colors.accentText : null,
        quiet: lit ? colors.textPrimary : null,
      ),
      SettingsTilesSkin.chosen => _ClassicFace(
        tile: tile,
        icon: icon,
        title: title,
        on: on,
        bold: lit,
      ),
      SettingsTilesSkin.panel => _ClassicFace(
        tile: tile,
        icon: icon,
        title: title,
        on: on,
        ink: lit ? colors.accentText : null,
        bold: lit,
      ),
      SettingsTilesSkin.disc => _DiscFace(
        tile: tile,
        icon: icon,
        title: title,
        on: on,
      ),
      SettingsTilesSkin.figures => _FigureFace(
        tile: tile,
        icon: icon,
        title: title,
        on: on,
      ),
      SettingsTilesSkin.icons => _IconFace(
        tile: tile,
        icon: icon,
        title: title,
        on: on,
      ),
      SettingsTilesSkin.wells => _WellFace(
        tile: tile,
        icon: icon,
        title: title,
        on: on,
      ),
    };
  }
}

/// Icon and title over the tile's state: what the tone, the chosen row and
/// the panel share.
class _ClassicFace extends StatelessWidget {
  const _ClassicFace({
    required this.tile,
    required this.icon,
    required this.title,
    required this.on,
    this.ink,
    this.quiet,
    this.bold = false,
  });

  final SettingsTile tile;
  final IconData icon;
  final String title;
  final bool? on;

  final Color? ink;

  final Color? quiet;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final color = ink ?? colors.textPrimary;
    final full = tile.size == SettingsTileSize.full;
    TextStyle weighed(TextStyle style) => bold ? _semibold(style) : style;
    if (tile.size == SettingsTileSize.small) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Icon(icon, size: AppIconSize.md, color: color),
          _Caption(title, style: weighed(_captionStyle(context, color))),
        ],
      );
    }
    final state = switch (tile.content) {
      LinkTile(:final link) => _Line(settingWhere(link, l10n), color: quiet),
      SwitchTile() => _Line(
        on ?? false ? l10n.commonOn : l10n.commonOff,
        color: quiet,
      ),
      StatusTile(status: SettingsStatus.connection) => _ConnectionState(
        full: full,
        quiet: quiet,
        time: ink,
      ),
      StatusTile(status: SettingsStatus.ports) => _PortsState(full: full),
      StatusTile(status: SettingsStatus.server) => _ServerState(full: full),
      StatusTile(status: SettingsStatus.traffic) => _TrafficState(full: full),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: AppIconSize.md, color: color),
            SizedBox(width: context.spacing.sm),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: weighed(context.typography.body.copyWith(color: color)),
              ),
            ),
          ],
        ),
        const Spacer(),
        state,
      ],
    );
  }
}

TextStyle _captionStyle(BuildContext context, Color color) =>
    context.typography.label.copyWith(color: color, height: _captionHeight);

class _Caption extends StatelessWidget {
  const _Caption(this.text, {required this.style, this.align});

  final String text;
  final TextStyle style;
  final TextAlign? align;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 2,
    textAlign: align,
    overflow: TextOverflow.ellipsis,
    style: style,
  );
}

class _Line extends StatelessWidget {
  const _Line(this.text, {this.color, this.style});

  final String text;
  final Color? color;

  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: (style ?? context.typography.label).copyWith(
      color: color ?? context.colors.textSecondary,
    ),
  );
}

class _Mark extends StatelessWidget {
  const _Mark({
    required this.icon,
    required this.lit,
    required this.dimension,
    this.square = false,
    this.sunken = false,
  });

  final IconData icon;
  final bool lit;
  final double dimension;
  final bool square;

  /// Off, it sits in the card rather than over it.
  final bool sunken;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: dimension,
      height: dimension,
      decoration: BoxDecoration(
        color: lit
            ? colors.accent
            : (sunken ? colors.surfaceSunken : colors.surfaceRaised),
        shape: square ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: square ? BorderRadius.circular(dimension * 0.3) : null,
      ),
      child: Icon(
        icon,
        size: math.min(dimension * 0.5, AppIconSize.lg),
        color: lit ? colors.onAccent : colors.textPrimary,
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.tile, required this.title, required this.on});

  final SettingsTile tile;
  final String title;
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final body = context.typography.body.copyWith(color: colors.textPrimary);
    final first = switch (tile.content) {
      StatusTile(status: SettingsStatus.server) => _ServerName(style: body),
      _ => Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: body,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        first,
        _Reading(tile: tile, on: on),
      ],
    );
  }
}

class _Reading extends StatelessWidget {
  const _Reading({required this.tile, required this.on});

  final SettingsTile tile;
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final label = context.typography.label.copyWith(
      color: context.colors.textSecondary,
    );
    return switch (tile.content) {
      LinkTile(:final link) => _Line(settingWhere(link, l10n)),
      SwitchTile() => _Line(on ?? false ? l10n.commonOn : l10n.commonOff),
      StatusTile(status: SettingsStatus.connection) => _ConnectionLine(
        style: label,
      ),
      StatusTile(status: SettingsStatus.ports) => _PortsSummary(style: label),
      StatusTile(status: SettingsStatus.server) => _Ping(style: label),
      StatusTile(status: SettingsStatus.traffic) => _Rates(style: label),
    };
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.tile, required this.big});

  final SettingsTile tile;

  final TextStyle big;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final label = context.typography.label.copyWith(
      color: colors.textSecondary,
    );
    final big = this.big.copyWith(color: colors.textPrimary);
    return switch (tile.content) {
      StatusTile(status: SettingsStatus.connection) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SessionTime(style: big.copyWith(color: colors.accentText)),
          _ServerName(style: label),
        ],
      ),
      StatusTile(status: SettingsStatus.server) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Ping(style: big, barHeight: AppIconSize.md),
          _Protocol(style: label),
        ],
      ),
      StatusTile(status: SettingsStatus.ports) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _PortChips(),
          _PortsSummary(style: label),
        ],
      ),
      StatusTile(status: SettingsStatus.traffic) => _TrafficColumns(
        big: big,
        small: label,
      ),
      _ => const SizedBox.shrink(),
    };
  }
}

class _DiscFace extends StatelessWidget {
  const _DiscFace({
    required this.tile,
    required this.icon,
    required this.title,
    required this.on,
  });

  final SettingsTile tile;
  final IconData icon;
  final String title;
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final lit = on ?? false;
    if (tile.size == SettingsTileSize.small) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _Mark(icon: icon, lit: lit, dimension: _smallMark),
          _Caption(title, style: _captionStyle(context, colors.textPrimary)),
        ],
      );
    }
    final heading = Row(
      children: [
        _Mark(icon: icon, lit: lit, dimension: _disc),
        SizedBox(width: spacing.md),
        Expanded(
          child: _Heading(tile: tile, title: title, on: on),
        ),
      ],
    );
    if (tile.size != SettingsTileSize.full) return heading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading,
        const Spacer(),
        _Detail(tile: tile, big: context.typography.subtitle),
      ],
    );
  }
}

class _FigureFace extends StatelessWidget {
  const _FigureFace({
    required this.tile,
    required this.icon,
    required this.title,
    required this.on,
  });

  final SettingsTile tile;
  final IconData icon;
  final String title;
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final lit = on ?? false;
    final caption = _semibold(
      context.typography.label.copyWith(
        color: colors.textMuted,
        letterSpacing: 0.4,
      ),
    );
    final big = _figureStyle(context).copyWith(color: colors.textPrimary);
    if (tile.size == SettingsTileSize.small) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: AppIconSize.md,
                color: lit ? colors.accentText : colors.textSecondary,
              ),
              const Spacer(),
              if (on != null)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: lit ? colors.accentText : colors.surfaceRaised,
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox.square(dimension: 8),
                ),
            ],
          ),
          _Caption(title, style: _captionStyle(context, colors.textPrimary)),
        ],
      );
    }
    final (String head, Widget figure) = switch (tile.content) {
      LinkTile(:final link) => (
        settingWhere(link, l10n),
        _Line(
          title,
          color: colors.textPrimary,
          style: context.typography.subtitle,
        ),
      ),
      SwitchTile() => (
        title,
        _Line(
          lit ? l10n.commonOn : l10n.commonOff,
          color: lit ? colors.accentText : colors.textPrimary,
          style: big,
        ),
      ),
      StatusTile(status: SettingsStatus.connection) => (
        title,
        _SessionTime(
          style: big.copyWith(color: colors.accentText),
          otherwise: _ServerName(style: context.typography.subtitle),
        ),
      ),
      StatusTile(status: SettingsStatus.server) => (
        title,
        _Ping(style: big, barHeight: AppIconSize.md),
      ),
      StatusTile(status: SettingsStatus.ports) => (
        title,
        _PortNumbers(style: big),
      ),
      StatusTile(status: SettingsStatus.traffic) =>
        tile.size == SettingsTileSize.full
            ? (
                title,
                _TrafficColumns(big: big, small: context.typography.label),
              )
            : (title, _Rates(style: context.typography.subtitle)),
    };
    final foot = switch (tile.content) {
      StatusTile(status: SettingsStatus.connection) ||
      StatusTile(
        status: SettingsStatus.server,
      ) when tile.size == SettingsTileSize.full => _ServerName(
        style: context.typography.label.copyWith(color: colors.textSecondary),
      ),
      StatusTile(status: SettingsStatus.ports)
          when tile.size == SettingsTileSize.full =>
        _PortsSummary(style: context.typography.label),
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          head,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: caption,
        ),
        const Spacer(),
        SizedBox(height: spacing.xs),
        figure,
        ?foot,
      ],
    );
  }
}

class _IconFace extends StatelessWidget {
  const _IconFace({
    required this.tile,
    required this.icon,
    required this.title,
    required this.on,
  });

  final SettingsTile tile;
  final IconData icon;
  final String title;
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final lit = on ?? false;
    final mark = _Mark(icon: icon, lit: lit, dimension: _square, square: true);
    if (tile.size == SettingsTileSize.small) {
      return Column(
        children: [
          mark,
          SizedBox(height: spacing.xs),
          _Caption(
            title,
            align: TextAlign.center,
            style: _iconCaptionStyle(context)
                .copyWith(color: colors.textPrimary),
          ),
        ],
      );
    }
    final heading = Row(
      children: [
        mark,
        SizedBox(width: spacing.sm),
        Expanded(
          child: _Heading(tile: tile, title: title, on: on),
        ),
      ],
    );
    if (tile.size != SettingsTileSize.full) {
      return Align(alignment: AlignmentDirectional.topStart, child: heading);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading,
        SizedBox(height: spacing.sm),
        Divider(height: 1, thickness: 1, color: colors.surfaceRaised),
        SizedBox(height: spacing.sm),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.bottomStart,
            child: _Detail(tile: tile, big: context.typography.subtitle),
          ),
        ),
      ],
    );
  }
}

class _WellFace extends StatelessWidget {
  const _WellFace({
    required this.tile,
    required this.icon,
    required this.title,
    required this.on,
  });

  final SettingsTile tile;
  final IconData icon;
  final String title;
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final lit = on ?? false;
    if (tile.size == SettingsTileSize.small) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _Mark(
            icon: icon,
            lit: lit,
            dimension: _smallMark,
            square: true,
            sunken: true,
          ),
          _Caption(title, style: _captionStyle(context, colors.textPrimary)),
        ],
      );
    }
    final value = context.typography.subtitle.copyWith(
      color: colors.textPrimary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final label = context.typography.label.copyWith(
      color: colors.textSecondary,
    );
    final full = tile.size == SettingsTileSize.full;
    final connection =
        tile.content == const StatusTile(SettingsStatus.connection);
    final head = switch (tile.content) {
      StatusTile(status: SettingsStatus.connection) ||
      StatusTile(status: SettingsStatus.server) => _ServerName(style: label),
      _ => _Line(title),
    };
    final Widget well = switch (tile.content) {
      LinkTile(:final link) => _Line(settingWhere(link, l10n)),
      SwitchTile() => _Line(
        lit ? l10n.commonOn : l10n.commonOff,
        color: lit ? colors.accentText : colors.textPrimary,
        style: value,
      ),
      StatusTile(status: SettingsStatus.connection) => Row(
        children: [
          Expanded(
            child: _SessionTime(
              style: value.copyWith(color: colors.accentText),
              otherwise: _Line(title, color: colors.textPrimary, style: value),
            ),
          ),
          Icon(
            icon,
            size: AppIconSize.sm,
            color: lit ? colors.accentText : colors.textSecondary,
          ),
        ],
      ),
      StatusTile(status: SettingsStatus.server) => _Ping(style: value),
      StatusTile(status: SettingsStatus.ports) => _PortsSummary(style: value),
      StatusTile(status: SettingsStatus.traffic) when full => _TrafficColumns(
        big: value,
        small: label,
      ),
      StatusTile(status: SettingsStatus.traffic) => _Rates(
        style: context.typography.body.copyWith(color: colors.textPrimary),
      ),
    };
    final inside = switch (tile.content) {
      StatusTile(status: SettingsStatus.traffic) => well,
      StatusTile() when full => _Detail(tile: tile, big: value),
      _ => well,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: spacing.xs),
          child: Row(
            children: [
              if (!connection) ...[
                Icon(icon, size: AppIconSize.sm, color: colors.textSecondary),
                SizedBox(width: spacing.xs),
              ],
              Expanded(child: head),
            ],
          ),
        ),
        SizedBox(height: spacing.xs),
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceSunken,
              borderRadius: context.radii.mdAll,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: spacing.sm,
                vertical: full ? spacing.sm : spacing.xs,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: inside,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The time ticks here alone, so the tile around it does not rebuild.
class _ConnectionState extends ConsumerWidget {
  const _ConnectionState({required this.full, this.quiet, this.time});

  final bool full;
  final Color? quiet;
  final Color? time;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final label = context.typography.label.copyWith(
      color: quiet ?? context.colors.textSecondary,
    );
    final name = _ServerName(style: label);
    final settled = ref.watch(sessionSettledProvider);
    final duration = settled
        ? _SessionTime(
            style: context.typography.label.copyWith(
              color: time ?? context.colors.textSecondary,
            ),
          )
        : null;
    if (!full) return duration ?? name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [name, ?duration],
    );
  }
}

/// While the session holds, how long it has, else [otherwise].
class _SessionTime extends ConsumerWidget {
  const _SessionTime({required this.style, this.otherwise});

  final TextStyle style;
  final Widget? otherwise;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(sessionSettledProvider)) {
      return otherwise ?? const SizedBox.shrink();
    }
    return Text(
      formatSessionDuration(ref.watch(connectionDurationControllerProvider)),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}

class _ConnectionLine extends StatelessWidget {
  const _ConnectionLine({required this.style});

  final TextStyle style;

  @override
  Widget build(BuildContext context) => _SessionTime(
    style: style,
    otherwise: _ServerName(style: style),
  );
}

class _ServerName extends ConsumerWidget {
  const _ServerName({required this.style});

  final TextStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final server = ref.watch(activeServerProvider);
    if (server == null) {
      return Text(
        l10n.homeNoServer,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    return PrivateText(
      serverTitle(server, l10n),
      category: ref.serverNamePrivacyOf(server),
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      revealable: false,
    );
  }
}

class _Protocol extends ConsumerWidget {
  const _Protocol({required this.style});

  final TextStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(activeServerProvider);
    if (server == null || server.isLocalSession) return const SizedBox.shrink();
    final container = server.defaultContainer;
    if (container == null) return const SizedBox.shrink();
    return Text(
      protocolLabel(container, AppLocalizations.of(context), full: true),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}

class _Ping extends ConsumerWidget {
  const _Ping({required this.style, this.barHeight, this.held = true});

  final TextStyle style;

  /// Whether a dash keeps the place of a reading not taken yet.
  final bool held;

  final double? barHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(activeServerProvider);
    if (server == null) return const SizedBox.shrink();
    return LivenessBuilder(
      serverId: server.id,
      empty: held
          ? Text('—', style: style.copyWith(color: context.colors.textMuted))
          : const SizedBox.shrink(),
      builder: (context, status) => Row(
        children: [
          PingBars(status: status, height: barHeight ?? AppIconSize.sm * 0.8),
          SizedBox(width: context.spacing.xs),
          Expanded(
            child: Text(
              status.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(color: status.color),
            ),
          ),
        ],
      ),
    );
  }
}

class _ServerState extends ConsumerWidget {
  const _ServerState({required this.full});

  final bool full;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final server = ref.watch(activeServerProvider);
    if (server == null) return _Line(l10n.homeNoServer);
    final label = context.typography.label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ServerName(style: label.copyWith(color: colors.textPrimary)),
        if (full) _Protocol(style: label.copyWith(color: colors.textSecondary)),
        _Ping(style: label, held: false),
      ],
    );
  }
}

Map<int, Set<ForwardedProtocol>> _portsOf(WidgetRef ref) {
  final leases =
      ref.watch(portMapperStatusControllerProvider).value?.leases ??
      const <PortLease>[];
  final ports = <int, Set<ForwardedProtocol>>{};
  for (final lease in leases) {
    (ports[lease.external] ??= {}).add(lease.protocol);
  }
  return ports;
}

class _PortsSummary extends ConsumerWidget {
  const _PortsSummary({required this.style});

  final TextStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final numbers = _portsOf(ref).keys.toList()..sort();
    if (numbers.isEmpty) {
      return _Line(l10n.settingsTilePortsNone, style: style);
    }
    return _Line(
      '${l10n.portRangeCount(numbers.length)} · ${numbers.join(', ')}',
      color: colors.success,
      style: style,
    );
  }
}

class _PortNumbers extends ConsumerWidget {
  const _PortNumbers({required this.style});

  final TextStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final numbers = _portsOf(ref).keys.toList()..sort();
    if (numbers.isEmpty) {
      return _Line(
        AppLocalizations.of(context).settingsTilePortsNone,
        style: context.typography.subtitle,
      );
    }
    return _Line(
      numbers.join(', '),
      color: context.colors.textPrimary,
      style: style,
    );
  }
}

class _PortChips extends ConsumerWidget {
  const _PortChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ports = _portsOf(ref);
    final numbers = ports.keys.toList()..sort();
    if (numbers.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.sm),
      child: Wrap(
        spacing: context.spacing.xs,
        runSpacing: context.spacing.xs,
        children: [
          for (final number in numbers)
            _Chip(
              '$number ${[for (final protocol in ports[number] ?? const <ForwardedProtocol>{}) protocol.wireName.toUpperCase()].join('·')}',
            ),
        ],
      ),
    );
  }
}

class _PortsState extends StatelessWidget {
  const _PortsState({required this.full});

  final bool full;

  @override
  Widget build(BuildContext context) {
    final summary = _PortsSummary(style: context.typography.label);
    if (!full) return summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [const _PortChips(), summary],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.colors.surfaceRaised,
      borderRadius: context.radii.smAll,
    ),
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: context.spacing.sm),
      child: Text(
        text,
        style: context.typography.mono.copyWith(
          color: context.colors.textPrimary,
        ),
      ),
    ),
  );
}

class _Rates extends ConsumerWidget {
  const _Rates({required this.style});

  final TextStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    if (!ref.watch(sessionSettledProvider)) {
      return _Line(l10n.settingsTileNotConnected, style: style);
    }
    final statistics = ref.watch(tunnelStatisticsControllerProvider);
    return _Line(
      '↓ ${formatByteRate(statistics.receivedBytesPerSecond, l10n)}'
      '  ↑ ${formatByteRate(statistics.sentBytesPerSecond, l10n)}',
      color: style.color ?? context.colors.textPrimary,
      style: style,
    );
  }
}

/// Each way of the session in a column of its own: its rate in [big], what
/// it carried so far under it.
class _TrafficColumns extends ConsumerWidget {
  const _TrafficColumns({required this.big, required this.small});

  final TextStyle big;
  final TextStyle small;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    if (!ref.watch(sessionSettledProvider)) {
      return _Line(l10n.settingsTileNotConnected, style: small);
    }
    final statistics = ref.watch(tunnelStatisticsControllerProvider);
    Widget way(String rate, String carried) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _Line(rate, color: colors.textPrimary, style: big),
          _Line(carried, style: small),
        ],
      ),
    );
    return Row(
      children: [
        way(
          '↓ ${formatByteRate(statistics.receivedBytesPerSecond, l10n)}',
          '${l10n.clientsReceived} '
              '${formatByteAmount(statistics.receivedBytes, l10n)}',
        ),
        way(
          '↑ ${formatByteRate(statistics.sentBytesPerSecond, l10n)}',
          '${l10n.clientsSent} ${formatByteAmount(statistics.sentBytes, l10n)}',
        ),
      ],
    );
  }
}

class _TrafficState extends ConsumerWidget {
  const _TrafficState({required this.full});

  final bool full;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final label = context.typography.label;
    final rates = _Rates(style: label);
    if (!full || !ref.watch(sessionSettledProvider)) return rates;
    final statistics = ref.watch(tunnelStatisticsControllerProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Line(
          '${l10n.clientsReceived} ${formatByteAmount(statistics.receivedBytes, l10n)}'
          ' · ${l10n.clientsSent} ${formatByteAmount(statistics.sentBytes, l10n)}',
        ),
        rates,
      ],
    );
  }
}
