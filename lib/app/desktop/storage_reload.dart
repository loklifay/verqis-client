import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/desktop/service_client.dart';
import '../../data/desktop/service_protocol.dart';
import '../../data/desktop/service_providers.dart';
import '../../features/networks/trusted_networks_providers.dart';
import '../../features/settings/mcp_providers.dart';
import '../../features/servers/servers_providers.dart';
import '../../features/settings/settings_profiles_providers.dart';
import '../../features/traffic/traffic_providers.dart';
import '../theme/theme_providers.dart';

/// Re-reads the documents when the console binary, via the service, says it
/// wrote them. The service tells only the windows subscribed at that moment, so
/// each connection that becomes ready, the first too, reads them again.
class StorageReloadWatch extends ConsumerStatefulWidget {
  const StorageReloadWatch({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<StorageReloadWatch> createState() => _StorageReloadWatchState();
}

class _StorageReloadWatchState extends ConsumerState<StorageReloadWatch> {
  StreamSubscription<ServiceNotification>? _requests;
  StreamSubscription<ServiceStatus>? _statuses;

  ServiceStatus? _last;

  Future<void>? _reading;
  bool _readAgain = false;

  @override
  void initState() {
    super.initState();
    final client = ref.read(serviceClientProvider);
    _requests = client.notifications
        .where(
          (notification) => notification.method == ServiceProtocol.notifyReload,
        )
        .listen((_) => _askReload());
    _statuses = client.statuses.listen(_noteStatus);
    _noteStatus(client.status);
  }

  @override
  void dispose() {
    unawaited(_requests?.cancel());
    unawaited(_statuses?.cancel());
    super.dispose();
  }

  void _noteStatus(ServiceStatus status) {
    final back = status == ServiceStatus.ready && _last != status;
    _last = status;
    if (back) _askReload();
  }

  /// One read at a time, asks that arrive meanwhile make one more after it.
  void _askReload() {
    if (_reading != null) {
      _readAgain = true;
      return;
    }
    _reading = () async {
      try {
        do {
          _readAgain = false;
          await _reload();
        } while (_readAgain && mounted);
      } finally {
        _reading = null;
      }
    }();
  }

  @override
  Widget build(BuildContext context) => widget.child;

  /// Settings first: their store caches, and dependants must find the document.
  Future<void> _reload() async {
    await ref.read(sharedPreferencesProvider).reloadCache();
    if (!mounted) return;
    ref
      ..invalidate(sharedPreferencesProvider)
      ..invalidate(serversControllerProvider)
      ..invalidate(trafficPolicyControllerProvider)
      ..invalidate(settingsProfilesControllerProvider)
      ..invalidate(networkRulesControllerProvider)
      ..invalidate(mcpAccessControllerProvider);
  }
}
