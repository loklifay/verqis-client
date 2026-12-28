import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/traffic/checked_service.dart';
import '../install/patches/outbound_address_patch.dart';
import '../install/warp_route.dart';
import '../ssh/server_session.dart';
import '../ssh/ssh_session.dart';

export '../../domain/traffic/checked_service.dart';

enum ServiceReach {
  available,
  unsupported,
  unanswered,

  /// A rule takes the site past the tunnel, so nobody asked it.
  pastTunnel,
}

/// [region] is the country the service placed the server in, as the service
/// writes it: Gemini answers in three letters, the rest in two.
typedef ServiceAnswer = ({
  CheckedService service,
  ServiceReach reach,
  String? region,
});

enum ExitRoute { machine, pinned, warp }

/// `source` is the pinned address, null for the other routes.
typedef ExitAnswers = ({
  ExitRoute route,
  String? source,
  List<ServiceAnswer> answers,
});

sealed class ServiceCheck {
  const ServiceCheck();
}

final class ServicesAnswered extends ServiceCheck {
  const ServicesAnswered(this.exits);

  /// The machine's own route first, then every pinned address, then WARP.
  final List<ExitAnswers> exits;
}

final class CurlMissing extends ServiceCheck {
  const CurlMissing();
}

/// The lowercase code of the country the services agree the server is in. Null
/// when fewer than two name it or they differ.
String? countryOfExit(ExitAnswers exit) {
  final named = [
    for (final answer in exit.answers)
      if (answer.region case final String region when region.length == 2)
        region.toLowerCase(),
  ];
  return named.length > 1 && named.toSet().length == 1 ? named.first : null;
}

/// Entrances pinned to another address, keyed by it. IPv4 literals only: the
/// check binds with `-4`, and they go into a shell line unquoted.
Map<String, List<ContainerConfig>> pinnedExitsOf(Server server) {
  final exits = <String, List<ContainerConfig>>{};
  for (final container in server.containers) {
    final pinned = OutboundAddressPatch.addressOf(
      container.settingsOfPatch(ServerPatchId.outboundAddress),
    );
    if (pinned == null || pinned == server.hostName) continue;
    if (InternetAddress.tryParse(pinned)?.type != InternetAddressType.IPv4) {
      continue;
    }
    (exits[pinned] ??= []).add(container);
  }
  return exits;
}

const String _machineRoute = '-';
const String _warpRoute = 'warp';

/// One line per request: tab-separated source, name, status, redirect and
/// `|`-joined matches.
/// `-4` as a tunnel carries IPv4 unless the IPv6 patch says otherwise.
String serviceCheckCommand([List<String> pinned = const []]) =>
    _serviceCheckScript([_machineRoute, ...pinned]);

/// The same requests from inside the container with the WARP exit, by the way
/// that leads to WARP alone. The name is resolved there as well.
String warpServiceCheckCommand(ContainerConfig container) =>
    'sudo docker exec -i ${container.containerName} sh -c '
    '${quoteForShell(_serviceCheckScript(const [_warpRoute], warp: warpCurlRouteOf(container.container ?? DockerContainer.xray)))}';

String _serviceCheckScript(List<String> sources, {String warp = ''}) => [
  'if command -v curl >/dev/null 2>&1; then',
  _probeDefinition(warp),
  'for s in ${sources.join(' ')}; do',
  _probeCalls,
  'done',
  'wait',
  r'rm -rf "$d"',
  'else',
  'echo nocurl',
  'fi',
].join('\n');

String _probeDefinition(String warp) =>
    r'''
d=$(mktemp -d)
ua='''
    "'$serviceUserAgent'\n"
    r'''
probe() {
  s=$1; n=$2; u=$3; shift 3
  case "$s" in
    -) bind='' ;;
    warp) bind="'''
    '$warp'
    r'''" ;;
    *) bind="--interface $s" ;;
  esac
  w=$(curl -4 -s -m 12 $bind -A "$ua" -b '''
    "'$serviceCookie'"
    r''' -o "$d/$s-$n" -w '%{http_code} %{redirect_url}' "$u" 2>/dev/null)
  m=''
  for p in "$@"; do m="$m$(grep -o -e "$p" "$d/$s-$n" 2>/dev/null | sort -u | tr '\n' '|')"; done
  printf '%s\t%s\t%s\t%s\t%s\n' "$s" "$n" "${w%% *}" "${w#* }" "$m"
}''';

/// What is asked, and the signs looked for in the page, as `grep` spells them.
/// The signs are undocumented, read off live refusals.
typedef ServiceRequest = ({
  CheckedService service,
  String name,
  String url,
  List<String> signs,
});

const List<ServiceRequest> serviceRequests = [
  (
    service: CheckedService.chatGpt,
    name: 'openai',
    url: 'https://ios.chat.openai.com/',
    signs: ['unsupported_country'],
  ),
  (
    service: CheckedService.chatGpt,
    name: 'openai-trace',
    url: 'https://chatgpt.com/cdn-cgi/trace',
    signs: ['^loc=[A-Z0-9]*'],
  ),
  (
    service: CheckedService.claude,
    name: 'claude-trace',
    url: 'https://claude.ai/cdn-cgi/trace',
    signs: ['^loc=[A-Z0-9]*'],
  ),
  (
    service: CheckedService.gemini,
    name: 'gemini',
    url: 'https://gemini.google.com/',
    signs: [r',2,1,200,"[A-Z]\{3\}"'],
  ),
  (
    service: CheckedService.youTubePremium,
    name: 'youtube',
    url: 'https://www.youtube.com/premium?hl=en',
    signs: [_youTubeRefusal, '"GL":"[A-Z]*"'],
  ),
  (
    service: CheckedService.netflix,
    name: 'netflix',
    url: 'https://www.netflix.com/',
    signs: [],
  ),
  (
    service: CheckedService.spotify,
    name: 'spotify',
    url: 'https://accounts.spotify.com/en/login',
    signs: [],
  ),
];

final String _probeCalls = [
  for (final request in serviceRequests)
    [
      'probe "\$s" ${request.name}',
      for (final word in [request.url, ...request.signs]) "'$word'",
      '&',
    ].join(' '),
].join('\n');

/// A browser's, as a bare client is refused where a person is not.
const String serviceUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';

/// Skips the consent page YouTube shows in the EU.
const String serviceCookie = 'SOCS=CAI';

/// Past the twelve seconds of the slowest request, with a login in front.
const Duration _serviceCheckTimeout = Duration(seconds: 45);

/// Where Claude is not offered, the complement of anthropic.com/supported-countries
/// as of 2026-09-25.
const Set<String> _claudeRefusedRegions = {
  'AF', 'BY', 'CN', 'CU', 'HK', 'IR', 'KP', //
  'MM', 'MO', 'RU', 'SY', 'VE', 'YE',
};

/// Where the Gemini app is not offered, from its help page as of 2026-09-25.
/// Mainland China is listed there for Workspace only.
const Set<String> _geminiRefusedRegions = {
  'AFG', 'BLR', 'CHN', 'CUB', 'IRN', 'PRK', 'RUS', 'SYR', //
};

/// The container whose WARP exit is applied, by the server record.
ContainerConfig? _warpExitContainerOf(Server server) {
  for (final container in server.tunnelContainers) {
    if (container.hasPatch(ServerPatchId.warpExit)) return container;
  }
  return null;
}

Future<ServiceCheck> checkServices(Ref ref, Server server) async {
  final pinned = pinnedExitsOf(server).keys.toList();
  final warp = _warpExitContainerOf(server);
  try {
    final output = await withServerSession(ref, server, (session) async {
      final machine = await session.run(serviceCheckCommand(pinned));
      if (warp == null) return machine.stdout;
      final throughWarp = await session.run(warpServiceCheckCommand(warp));
      return '${machine.stdout}\n${throughWarp.stdout}';
    }).timeout(warp == null ? _serviceCheckTimeout : _serviceCheckTimeout * 2);
    return readServiceCheck(output, pinned: pinned, warp: warp != null);
  } on TimeoutException {
    throw const SshFailure(SshFailureReason.timeout);
  }
}

/// A request that left no line reads as unanswered.
ServiceCheck readServiceCheck(
  String output, {
  List<String> pinned = const [],
  bool warp = false,
}) {
  final probes = <String, Map<String, ServiceProbe>>{};
  for (final line in output.split('\n')) {
    if (line.trim() == 'nocurl') return const CurlMissing();
    final fields = line.trimRight().split('\t');
    if (fields.length < 3) continue;
    (probes[fields[0]] ??= {})[fields[1]] = ServiceProbe(
      status: int.tryParse(fields[2]) ?? 0,
      redirect: fields.elementAtOrNull(3) ?? '',
      matches: [
        for (final match in (fields.elementAtOrNull(4) ?? '').split('|'))
          if (match.isNotEmpty) match,
      ],
    );
  }

  ExitAnswers exit(ExitRoute route, String key) => (
    route: route,
    source: route == ExitRoute.pinned ? key : null,
    answers: [
      for (final service in CheckedService.values)
        serviceAnswerOf(service, probes[key] ?? const {}),
    ],
  );

  return ServicesAnswered([
    exit(ExitRoute.machine, _machineRoute),
    for (final address in pinned) exit(ExitRoute.pinned, address),
    if (warp) exit(ExitRoute.warp, _warpRoute),
  ]);
}

/// [probes] by the name of the request.
ServiceAnswer serviceAnswerOf(
  CheckedService service,
  Map<String, ServiceProbe> probes,
) {
  const unanswered = ServiceReach.unanswered;
  switch (service) {
    case CheckedService.chatGpt:
      final probe = probes['openai'];
      final region = probes['openai-trace']?.traceRegion;
      final reach = switch (probe) {
        ServiceProbe(answered: false) || null => unanswered,
        ServiceProbe(:final matches)
            when matches.contains('unsupported_country') =>
          ServiceReach.unsupported,
        _ => ServiceReach.available,
      };
      return (service: service, reach: reach, region: region);

    case CheckedService.claude:
      final region = probes['claude-trace']?.traceRegion;
      return (
        service: service,
        reach: _byRegion(region, _claudeRefusedRegions),
        region: region,
      );

    case CheckedService.gemini:
      final region = probes['gemini']?.matches
          .map((match) => _geminiRegion.firstMatch(match)?.group(1))
          .nonNulls
          .firstOrNull;
      return (
        service: service,
        reach: _byRegion(region, _geminiRefusedRegions),
        region: region,
      );

    case CheckedService.youTubePremium:
      final probe = probes['youtube'];
      final region = probe?.matches
          .map((match) => _youTubeRegion.firstMatch(match)?.group(1))
          .nonNulls
          .firstOrNull;
      final reach = switch (probe) {
        null => unanswered,
        ServiceProbe(:final matches) when matches.contains(_youTubeRefusal) =>
          ServiceReach.unsupported,
        ServiceProbe(status: 200) => ServiceReach.available,
        _ => unanswered,
      };
      return (service: service, reach: reach, region: region);

    case CheckedService.netflix:
      final probe = probes['netflix'];
      return (
        service: service,
        reach: _byStatus(probe),
        region: probe == null ? null : _netflixRegion(probe.redirect),
      );

    case CheckedService.spotify:
      final probe = probes['spotify'];
      final reach = probe != null && probe.redirect.contains('not-available')
          ? ServiceReach.unsupported
          : _byStatus(probe);
      return (service: service, reach: reach, region: null);
  }
}

ServiceReach _byRegion(String? region, Set<String> refused) => switch (region) {
  null => ServiceReach.unanswered,
  _ when refused.contains(region) => ServiceReach.unsupported,
  _ => ServiceReach.available,
};

/// A refusal by region is a 403 or a 451, anything else that answered is the
/// service at work, a redirect to the local storefront included.
ServiceReach _byStatus(ServiceProbe? probe) => switch (probe?.status) {
  null || 0 => ServiceReach.unanswered,
  403 || 451 => ServiceReach.unsupported,
  final int status when status < 400 => ServiceReach.available,
  _ => ServiceReach.unanswered,
};

String? _netflixRegion(String redirect) {
  final segment = Uri.tryParse(redirect)?.pathSegments.firstOrNull;
  if (segment == null) return null;
  return _storefront.firstMatch(segment)?.group(1)?.toUpperCase();
}

const String _youTubeRefusal = 'not available in your country';

final RegExp _geminiRegion = RegExp(r'"([A-Z]{3})"$');
final RegExp _youTubeRegion = RegExp(r'"GL":"([A-Z]{2})"');
final RegExp _storefront = RegExp(r'^([a-z]{2})(?:-[a-z]{2})?$');

final class ServiceProbe {
  const ServiceProbe({
    required this.status,
    required this.redirect,
    required this.matches,
  });

  /// Zero where curl got no answer at all.
  final int status;
  final String redirect;
  final List<String> matches;

  bool get answered => status != 0;

  String? get traceRegion {
    if (!answered) return null;
    for (final match in matches) {
      if (match.startsWith('loc=') && match.length > 4) {
        return match.substring(4);
      }
    }
    return null;
  }
}
