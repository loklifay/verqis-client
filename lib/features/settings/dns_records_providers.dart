import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/result.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/traffic/app_endpoint_list.dart';
import '../../data/traffic/exit_names_probe.dart';
import '../../data/traffic/name_probe.dart';
import '../../data/traffic/profile_policy.dart';
import '../../domain/connection/freeze_probe_host.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../servers/provider_rules_providers.dart';
import '../servers/servers_providers.dart';
import '../traffic/traffic_providers.dart';
import 'proxy_providers.dart';
import 'settings_providers.dart';

part 'dns_records_providers.g.dart';

/// Why the records being edited would not act on the connection chosen now,
/// null where they do or nothing says otherwise.
@riverpod
DnsRecordsIdle? dnsRecordsIdleNow(Ref ref) {
  final protocol = ref.watch(activeProtocolProvider);
  final onDesktop = ref.watch(onDesktopHostProvider);
  return dnsRecordsIdle(
    protocol: protocol,
    viaProxy: ref.watch(activeProxyProfileProvider).enabled,
    systemDns: systemDnsActs(
      ref.watch(editedTrafficPolicyProvider)?.systemDns ?? false,
      onDesktop: onDesktop,
      protocol: protocol,
    ),
    serviceAnswers: !onDesktop || ref.watch(serviceAnswersDnsRecordsProvider),
  );
}

/// The policy being edited as a session on the active server would route by it,
/// the sets of its key and its subscription included.
@riverpod
TrafficPolicy dnsRecordsRules(Ref ref) {
  final server = ref.watch(activeServerProvider);
  return rulesInEffect(
    ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty,
    server: server,
    flowConditions: ref.watch(ruleFlowConditionsControllerProvider),
    providerRules: switch (ref.watch(ruleSetsOfServerProvider(server?.id))) {
      Success(:final value) => value,
      Failure() => const [],
    },
    onDesktop: ref.watch(onDesktopHostProvider),
    routesNames: ref.watch(nameRoutingProvider),
  );
}

@riverpod
bool serviceAnswersDnsRecords(Ref ref) =>
    serviceCan(ref, (client) => client.answersDnsRecords);

/// The names the application asks for itself: what it fetches, its servers and
/// what its own checks of a connection look up.
@riverpod
Set<String> applicationNames(Ref ref) {
  final servers = ref.watch(serversControllerProvider).value;
  return {
    for (final endpoint in appEndpoints(
      serverGroups: servers?.catalog.groups ?? const [],
      ruleGroups: ref.watch(editedTrafficPolicyProvider)?.groups ?? const [],
    ))
      endpoint.host,
    for (final server in servers?.servers ?? const <Server>[])
      ?normalizeRuleValue(RuleKind.domain, server.hostName),
    for (final host in FreezeProbeHost.values) host.host,
    exitNamesHost,
    nameProbeHost,
  };
}
