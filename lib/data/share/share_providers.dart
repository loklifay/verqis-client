import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../platform/platform_providers.dart';
import 'file_exchange.dart';

part 'share_providers.g.dart';

/// A television answers the save picker with a stub, so there a file goes to
/// Downloads. The traits are read before the first frame.
@Riverpod(keepAlive: true)
FileExchange fileExchange(Ref ref) => PluginFileExchange(
  downloads: ref.watch(deviceTraitsControllerProvider).createsDocuments
      ? null
      : ref.watch(systemChannelProvider).saveToDownloads,
);
