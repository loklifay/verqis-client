import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';
import '../../domain/traffic/app_endpoints.dart';
import '../../domain/traffic/rule_group.dart';
import '../github_releases.dart';
import '../premium/gateway_transport.dart';

/// Where GitHub redirects a release download, checked 12.12.2026.
const String _releaseAssetsHost = 'release-assets.githubusercontent.com';

/// Every host the application fetches from: releases and the geo tables on
/// GitHub, the Premium gateway, each subscription and each list by link.
List<AppEndpoint> appEndpoints({
  required Iterable<ServerGroup> serverGroups,
  required Iterable<RuleGroup> ruleGroups,
}) {
  final found = <AppEndpoint?>{
    AppEndpoint.of(githubReleases.toString(), AppEndpointUse.releases),
    AppEndpoint.of('https://$_releaseAssetsHost/', AppEndpointUse.releases),
    AppEndpoint.of(gatewayAddress.toString(), AppEndpointUse.premiumGateway),
    for (final group in serverGroups)
      if (group.source case final SubscriptionSource source) ...[
        AppEndpoint.of(
          source.url,
          AppEndpointUse.subscription,
          label: group.name,
        ),
        if (source.fallback case final fallback?)
          AppEndpoint.of(
            fallback,
            AppEndpointUse.subscription,
            label: group.name,
          ),
      ],
    for (final group in ruleGroups)
      if (group.source case final source?)
        AppEndpoint.of(source.url, AppEndpointUse.ruleList, label: group.name),
  };
  return [...found.nonNulls];
}
