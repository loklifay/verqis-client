import 'package:meta/meta.dart';

import '../../domain/service/service_container.dart';
import '../ssh/ssh_session.dart';

/// One of Telegram's data centres as the proxy reaches it.
@immutable
final class TelegramDataCenter {
  const TelegramDataCenter({required this.number, required this.open});

  final int number;

  /// Whether the server's TCP connection to the address the proxy uses opened.
  final bool open;
}

/// What the server says about a Telegram proxy at the moment it is asked.
@immutable
final class TelegramProxyCheck {
  const TelegramProxyCheck({
    required this.running,
    this.listening = false,
    this.clientAddresses = 0,
    this.dataCenters = const <TelegramDataCenter>[],
    this.dataCentersChecked = true,
    this.addressListFetched,
  });

  /// Nothing inside a stopped container can be read, so the rest stays empty.
  final bool running;

  final bool listening;

  /// Distinct remote addresses with an established connection to the port:
  /// devices behind one NAT, or arriving through Docker's own proxy, are one.
  final int clientAddresses;

  /// Empty with [dataCentersChecked] when no address list could be read.
  final List<TelegramDataCenter> dataCenters;

  /// False when the host has no `bash` to knock with.
  final bool dataCentersChecked;

  /// When MTProxy's `proxy-multi.conf` was written: by the install, then once a
  /// day by the container. Telemt keeps its list in memory.
  final DateTime? addressListFetched;

  int get dataCentersOpen => dataCenters.where((center) => center.open).length;
}

/// Telegram's production data centres, which Telemt dials without middle
/// proxies.
const List<String> _directDataCenters = [
  '149.154.175.50',
  '149.154.167.51',
  '149.154.175.100',
  '149.154.167.91',
  '91.108.56.130',
];

const String _proxyConfigUrl = 'https://core.telegram.org/getProxyConfig';

const String _mtProxyAddressList = '/data/proxy-multi.conf';

/// One round trip of `key value` lines, the knocks run side by side so a closed
/// way out costs one timeout rather than five.
String telegramProxyCheckCommand(
  ServiceContainer service, {
  required bool middleProxy,
}) {
  final name = service.wireName;
  final addressList = switch (service) {
    ServiceContainer.mtProxy =>
      'sudo docker exec $name cat $_mtProxyAddressList 2>/dev/null',
    _ when middleProxy => 'curl -s --max-time 5 $_proxyConfigUrl 2>/dev/null',
    _ => [
      r"printf '%s\n'",
      for (final (index, address) in _directDataCenters.indexed)
        "'proxy_for ${index + 1} $address:443;'",
    ].join(' '),
  };
  final fetched = service == ServiceContainer.mtProxy
      ? "sudo docker exec $name stat -c 'fetched %Y' $_mtProxyAddressList "
            '2>/dev/null\n'
      : '';
  return '''
running=\$(sudo docker inspect -f '{{.State.Running}}' $name 2>/dev/null)
echo "running \$running"
if [ "\$running" = true ]; then
sudo docker exec $name cat /proc/net/tcp /proc/net/tcp6 2>/dev/null | sed 's/^/socket /'
${fetched}if command -v bash >/dev/null 2>&1; then
$addressList | sed -n 's/^proxy_for \\([1-5]\\) \\([0-9.]*\\):\\([0-9]*\\);.*/\\1 \\2 \\3/p' | awk '!seen[\$1]++' | { while read -r dc address port; do (timeout 4 bash -c "</dev/tcp/\$address/\$port" 2>/dev/null && echo "dc \$dc open" || echo "dc \$dc closed") & done; wait; }
else echo 'dc unchecked'; fi
fi
''';
}

Future<TelegramProxyCheck> checkTelegramProxy(
  SshSession session,
  ServiceContainer service, {
  required int port,
  required bool middleProxy,
}) async {
  final result = await session.run(
    telegramProxyCheckCommand(service, middleProxy: middleProxy),
  );
  return telegramProxyCheckOf(result.output, port: port);
}

/// Skips unknown lines: `sudo` writes into the same stream.
TelegramProxyCheck telegramProxyCheckOf(String output, {required int port}) {
  var running = false;
  var listening = false;
  var dataCentersChecked = true;
  DateTime? fetched;
  final clients = <String>{};
  final centers = <int, bool>{};

  for (final line in output.split('\n')) {
    final words = line.trim().split(RegExp(r'\s+'));
    switch (words) {
      case ['running', 'true']:
        running = true;
      case ['socket', _, final local, final remote, final state, ...]:
        if (_portOf(local) != port) continue;
        if (state == _listen) listening = true;
        if (state == _established) clients.add(_hostOf(remote));
      case ['fetched', final seconds]:
        if (int.tryParse(seconds) case final int value) {
          fetched = DateTime.fromMillisecondsSinceEpoch(value * 1000);
        }
      case ['dc', 'unchecked']:
        dataCentersChecked = false;
      case ['dc', final number, final state]:
        if (int.tryParse(number) case final int value) {
          centers[value] = state == 'open';
        }
    }
  }

  return TelegramProxyCheck(
    running: running,
    listening: listening,
    clientAddresses: clients.length,
    dataCenters: [
      for (final number in centers.keys.toList()..sort())
        TelegramDataCenter(number: number, open: centers[number] ?? false),
    ],
    dataCentersChecked: dataCentersChecked,
    addressListFetched: fetched,
  );
}

const String _listen = '0A';
const String _established = '01';

/// `/proc/net/tcp` writes `address:port` in hex.
int? _portOf(String endpoint) {
  final colon = endpoint.lastIndexOf(':');
  if (colon < 0) return null;
  return int.tryParse(endpoint.substring(colon + 1), radix: 16);
}

/// An IPv4 client of a dual-stack socket appears in `tcp6` as `::ffff:a.b.c.d`,
/// whose last word is the same hex `tcp` would write.
String _hostOf(String endpoint) {
  final colon = endpoint.lastIndexOf(':');
  final host = (colon < 0 ? endpoint : endpoint.substring(0, colon))
      .toUpperCase();
  const mapped = '0000000000000000FFFF0000';
  return host.length == 32 && host.startsWith(mapped)
      ? host.substring(mapped.length)
      : host;
}
