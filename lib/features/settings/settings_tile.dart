import 'package:meta/meta.dart';

import '../../app/setting_links.dart';
import '../../shared/widgets/app_reorder_grid.dart';

enum SettingsTileSize {
  small(1),
  wide(2),
  full(4);

  const SettingsTileSize(this.span);

  /// Columns out of [AppReorderGrid.columns].
  final int span;
}

enum SettingsStatus { connection, ports, server, traffic }

enum SettingsSwitch {
  killSwitch(SettingLink.killSwitch),
  dpiBypass(SettingLink.dpiBypass),
  splitTunneling(SettingLink.splitTunneling),
  proxy(SettingLink.proxy),
  dnsTunnelOnly(SettingLink.dnsTunnelOnly),
  autoConnect(SettingLink.applicationAutoConnect);

  const SettingsSwitch(this.link);

  /// Where the switch is held at length, and opens.
  final SettingLink link;
}

/// What a tile shows. [key] is what it is stored and pinned by.
@immutable
sealed class SettingsTileContent {
  const SettingsTileContent();

  String get key;

  /// The first is what a newly pinned tile takes.
  List<SettingsTileSize> get sizes;

  static SettingsTileContent? byKey(String key) => switch (key.split('.')) {
    ['status', final name] => switch (SettingsStatus.values.asNameMap()[name]) {
      final status? => StatusTile(status),
      null => null,
    },
    ['switch', final name] => switch (SettingsSwitch.values.asNameMap()[name]) {
      final which? => SwitchTile(which),
      null => null,
    },
    ['link', ...final id] => switch (SettingLink.byId(id.join('.'))) {
      final link? => LinkTile(link),
      null => null,
    },
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is SettingsTileContent && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

final class StatusTile extends SettingsTileContent {
  const StatusTile(this.status);

  final SettingsStatus status;

  @override
  String get key => 'status.${status.name}';

  @override
  List<SettingsTileSize> get sizes => const [
    SettingsTileSize.wide,
    SettingsTileSize.full,
  ];
}

final class SwitchTile extends SettingsTileContent {
  const SwitchTile(this.which);

  final SettingsSwitch which;

  @override
  String get key => 'switch.${which.name}';

  @override
  List<SettingsTileSize> get sizes => const [
    SettingsTileSize.small,
    SettingsTileSize.wide,
  ];
}

/// A screen of Settings, or one setting on it.
final class LinkTile extends SettingsTileContent {
  const LinkTile(this.link);

  final SettingLink link;

  @override
  String get key => 'link.${link.id}';

  @override
  List<SettingsTileSize> get sizes => const [
    SettingsTileSize.small,
    SettingsTileSize.wide,
  ];
}

@immutable
final class SettingsTile {
  const SettingsTile(this.content, this.size);

  final SettingsTileContent content;
  final SettingsTileSize size;

  String encode() => '${content.key}@${size.name}';

  /// Null for what this version does not know, or a size the content no
  /// longer takes.
  static SettingsTile? decode(String stored) {
    final at = stored.lastIndexOf('@');
    if (at < 0) return null;
    final content = SettingsTileContent.byKey(stored.substring(0, at));
    final size = SettingsTileSize.values.asNameMap()[stored.substring(at + 1)];
    if (content == null || size == null || !content.sizes.contains(size)) {
      return null;
    }
    return SettingsTile(content, size);
  }

  /// The next size the content takes, round to the first.
  SettingsTile resized() {
    final sizes = content.sizes;
    return SettingsTile(
      content,
      sizes[(sizes.indexOf(size) + 1) % sizes.length],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SettingsTile && other.content == content && other.size == size;

  @override
  int get hashCode => Object.hash(content, size);
}
