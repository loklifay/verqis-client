import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../data/config/xray_validation.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../domain/server/server.dart';

part 'import_preview_providers.g.dart';

/// Null when the core builds the server, or could not be asked.
@riverpod
Future<ConfigFailure?> importRefusal(Ref ref, Server server) =>
    xrayRefusal(ref.watch(tunnelChannelProvider), server);
