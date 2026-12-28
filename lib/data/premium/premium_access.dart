import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/server.dart';
import '../config/config_import.dart';
import '../share/share_export.dart';

/// A country's file handed to another device: as a key for this app or the
/// Amnezia app, and as the protocol's own file for anything else.
typedef PremiumAccess = ({SharePayload key, SharePayload file});

/// Named `<country> · <whom>`, as a key to a server of one's own is.
Result<PremiumAccess> premiumAccess(
  String file, {
  required String country,
  String? whom,
  ChosenIcon? icon,
}) {
  final Server imported;
  switch (importConfigFromText(file)) {
    case Failure(:final failure):
      return Result.failure(failure);
    case Success(:final value):
      imported = value.server;
  }
  final name = whom == null || whom.isEmpty ? country : '$country · $whom';
  final server = imported.copyWith(name: name, icon: icon);
  final native = switch (server.containers) {
    [final container] => nativePayload(server, container),
    _ => null,
  };
  if (native == null) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  return Result.success((key: amneziaPayload(server), file: native));
}
