import '../../domain/settings/proxy_profile.dart';
import '../../domain/traffic/telegram_relay.dart';

Uri telegramProxyLink(
  String address, {
  required ProxyProfile profile,
  bool web = false,
}) {
  final colon = address.lastIndexOf(':');
  final host = address.substring(0, colon);
  return telegramSocksLink(
    host: host.startsWith('[') ? host.substring(1, host.length - 1) : host,
    port: address.substring(colon + 1),
    user: profile.user,
    password: profile.password,
    web: web,
  );
}

/// For a shell on this machine, so on loopback whatever the mode: curl and git
/// take the credentials from the address and never ask for them.
String proxyShellCommand(ProxyProfile profile, {required bool powerShell}) {
  final credentials =
      '${_quotable(profile.user)}:${_quotable(profile.password)}';
  final address = profile.loopbackAddress;
  final http = 'http://$credentials@$address';
  final socks = 'socks5h://$credentials@$address';
  const local = 'localhost,127.0.0.1,::1';
  if (powerShell) {
    return "\$env:HTTP_PROXY='$http'; \$env:HTTPS_PROXY='$http'; "
        "\$env:ALL_PROXY='$socks'; \$env:NO_PROXY='$local'";
  }
  return "export http_proxy='$http' https_proxy='$http' "
      "all_proxy='$socks' no_proxy='$local'";
}

/// Inside single quotes of both shells: [Uri.encodeComponent] leaves `'` as is.
String _quotable(String part) =>
    Uri.encodeComponent(part).replaceAll("'", '%27');
