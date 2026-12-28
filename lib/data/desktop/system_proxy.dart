import 'dart:io';

import 'package:meta/meta.dart';
import 'package:win32_registry/win32_registry.dart';

import '../../core/logging/app_logger.dart';
import '../network/port_probe.dart';
import 'registry.dart';

const AppLogger _logger = AppLogger('system-proxy');

typedef ProxyEndpoint = ({String host, int port});

/// The proxy WinINet hands browsers for the signed-in user. Read by the window,
/// not the service: the service runs as SYSTEM and sees another user's hive.
@immutable
final class SystemProxySetting {
  const SystemProxySetting({this.servers = const [], this.autoConfigUrl});

  static const SystemProxySetting none = SystemProxySetting();

  /// Empty while `ProxyEnable` is off, whatever `ProxyServer` still holds.
  final List<ProxyEndpoint> servers;

  final String? autoConfigUrl;

  bool get isNone => servers.isEmpty && autoConfigUrl == null;
}

const String _internetSettings =
    r'Software\Microsoft\Windows\CurrentVersion\Internet Settings';

SystemProxySetting _readSystemProxy() =>
    readRegistry(
      CURRENT_USER,
      _internetSettings,
      (key) {
        final enabled = key.getInt('ProxyEnable') == 1;
        final server = key.getString('ProxyServer');
        final script = key.getString('AutoConfigURL');
        return SystemProxySetting(
          servers: enabled && server != null
              ? parseProxyServer(server)
              : const [],
          autoConfigUrl: script == null || script.trim().isEmpty
              ? null
              : script.trim(),
        );
      },
      onFailure: (error) =>
          _logger.info('Internet Settings could not be read: ${error.message}'),
    ) ??
    SystemProxySetting.none;

/// `host:port`, or per scheme as `http=host:port;https=host:port;socks=...`,
/// sometimes with a scheme in front. A duplicate is listed once.
List<ProxyEndpoint> parseProxyServer(String text) {
  final found = <ProxyEndpoint>[];
  for (final part in text.split(';')) {
    var entry = part.trim();
    final assignment = entry.indexOf('=');
    if (assignment >= 0) entry = entry.substring(assignment + 1).trim();
    final scheme = entry.indexOf('://');
    if (scheme >= 0) entry = entry.substring(scheme + 3);
    if (entry.endsWith('/')) entry = entry.substring(0, entry.length - 1);
    final colon = entry.lastIndexOf(':');
    if (colon <= 0) continue;
    var host = entry.substring(0, colon);
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    final port = int.tryParse(entry.substring(colon + 1));
    if (port == null || port < 1 || port > 65535) continue;
    final endpoint = (host: host, port: port);
    if (!found.contains(endpoint)) found.add(endpoint);
  }
  return found;
}

/// Only such a proxy is checked: dialling one elsewhere would contact a third
/// party.
bool isLoopbackHost(String host) {
  if (host.toLowerCase() == 'localhost') return true;
  return InternetAddress.tryParse(host)?.isLoopback ?? false;
}

sealed class SystemProxyFinding {
  const SystemProxyFinding();
}

final class NoSystemProxy extends SystemProxyFinding {
  const NoSystemProxy();
}

/// A loopback proxy nothing listens on, usually left by a program that quit:
/// whatever obeys it reaches nothing, with the tunnel or without.
@immutable
final class DeadSystemProxy extends SystemProxyFinding {
  const DeadSystemProxy(this.endpoint);

  final ProxyEndpoint endpoint;

  @override
  bool operator ==(Object other) =>
      other is DeadSystemProxy && other.endpoint == endpoint;

  @override
  int get hashCode => endpoint.hashCode;
}

/// Browsers go through another program first, which decides what reaches the
/// tunnel.
@immutable
final class SystemProxyInUse extends SystemProxyFinding {
  const SystemProxyInUse(this.setting);

  final SystemProxySetting setting;

  /// The port of this app's own proxy mode, put there by hand. The service
  /// listens on IPv4 only, so a proxy on `::1` is another program's.
  bool isOnly(int port) =>
      setting.autoConfigUrl == null &&
      setting.servers.every(
        (endpoint) => _reachesOwn(endpoint.host) && endpoint.port == port,
      );

  static bool _reachesOwn(String host) {
    if (host.toLowerCase() == 'localhost') return true;
    final address = InternetAddress.tryParse(host);
    return address != null &&
        address.type == InternetAddressType.IPv4 &&
        address.isLoopback;
  }
}

typedef SystemProxyCheck = Future<SystemProxyFinding> Function();

Future<SystemProxyFinding> checkSystemProxy() async {
  final setting = _readSystemProxy();
  for (final endpoint in setting.servers) {
    if (isLoopbackHost(endpoint.host) &&
        !await listensOnLoopback(endpoint.host, endpoint.port)) {
      return DeadSystemProxy(endpoint);
    }
  }
  return setting.isNone ? const NoSystemProxy() : SystemProxyInUse(setting);
}
