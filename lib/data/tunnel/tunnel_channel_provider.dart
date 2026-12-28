import 'dart:async';
import 'dart:io';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../desktop/service_providers.dart';
import '../platform/host_capabilities.dart';
import 'android_tunnel_channel.dart';
import 'desktop_tunnel_channel.dart';
import 'tunnel_channel.dart';
import 'unsupported_tunnel_channel.dart';

part 'tunnel_channel_provider.g.dart';

@Riverpod(keepAlive: true)
TunnelChannel tunnelChannel(Ref ref) {
  if (Platform.isAndroid) return AndroidTunnelChannel();
  if (hasDesktopService) {
    final channel = DesktopTunnelChannel(ref.watch(serviceClientProvider));
    ref.onDispose(() => unawaited(channel.dispose()));
    return channel;
  }
  return const UnsupportedTunnelChannel();
}
