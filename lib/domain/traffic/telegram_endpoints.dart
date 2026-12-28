import 'package:meta/meta.dart';

import '../../core/collections.dart';

/// What the Telegram relay tries before `kwsN.web.telegram.org`, in this
/// order. The router asks a host given twice once.
@immutable
final class TelegramEndpoints {
  const TelegramEndpoints({
    this.fronting = const [],
    this.workers = const [],
    this.community = const [],
  });

  static const TelegramEndpoints none = TelegramEndpoints();

  /// Base domains of the person's own Cloudflare zone, `kwsN.<base>`.
  final List<String> fronting;

  /// Hosts of the person's own Cloudflare Worker, told the datacenter to open.
  final List<String> workers;

  /// Shared zones, last of the fronts: whoever runs one sees when Telegram is
  /// used, though not what it carries.
  final List<String> community;

  @override
  bool operator ==(Object other) =>
      other is TelegramEndpoints &&
      listsEqual(other.fronting, fronting) &&
      listsEqual(other.workers, workers) &&
      listsEqual(other.community, community);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(fronting),
    Object.hashAll(workers),
    Object.hashAll(community),
  );
}
