import '../../domain/server/server_catalog.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/subscription.dart';
import 'json_read.dart';
import 'premium_codec.dart';
import 'subscription_codec.dart';

const String _server = 'server';
const String _group = 'group';
const String _id = 'id';
const String _name = 'name';
const String _icon = 'icon';
const String _hidden = 'hidden';
const String _servers = 'servers';
const String _pinned = 'pinned';
const String _subscription = 'subscription';
const String _premium = 'premium';

List<Map<String, Object?>> encodeServerCatalog(ServerCatalog catalog) => [
  for (final entry in catalog.entries)
    switch (entry) {
      ServerEntry(:final serverId) => <String, Object?>{_server: serverId},
      GroupEntry(:final group) => <String, Object?>{
        _group: <String, Object?>{
          _id: group.id,
          _name: group.name,
          if (group.icon case final icon?) _icon: icon.storedValue,
          if (group.hidden) _hidden: true,
          _servers: group.serverIds,
          if (group.pinned.isNotEmpty) _pinned: [...group.pinned],
          ...switch (group.source) {
            final SubscriptionSource source => {
              _subscription: encodeSubscription(source),
            },
            final PremiumSource source => {_premium: encodePremium(source)},
            null => const <String, Object?>{},
          },
        },
      },
    },
];

/// A row this build cannot read is dropped. The servers it held come back at
/// the end when the catalog is normalized.
ServerCatalog decodeServerCatalog(Map<String, Object?> entries, String key) =>
    ServerCatalog([
      for (final row in readObjectList(entries, key))
        if (readString(row, _server) case final String serverId)
          ServerEntry(serverId)
        else if (_decodeGroup(readObject(row, _group))
            case final ServerGroup group)
          GroupEntry(group),
    ]);

ServerGroup? _decodeGroup(Map<String, Object?> json) {
  final id = readString(json, _id);
  if (id == null) return null;
  return ServerGroup(
    id: id,
    name: readString(json, _name) ?? '',
    icon: ChosenIcon.parse(readString(json, _icon)),
    hidden: readBool(json, _hidden) ?? false,
    serverIds: readStringList(json, _servers),
    pinned: readStringList(json, _pinned).toSet(),
    source:
        decodeSubscription(readObject(json, _subscription)) ??
        decodePremium(readObject(json, _premium)),
  );
}
