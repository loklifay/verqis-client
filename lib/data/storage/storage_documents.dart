/// Document names, outside the providers because the console binary opens the
/// same files. Each concern has its own document: [SecureStore] writes one
/// whole, and an edit must not rewrite every server config.
library;

/// Every encrypted document the app keeps. The reset deletes each of them, so
/// a document opened by a name of its own would outlive it.
enum EncryptedDocument {
  /// Not `shared_preferences`: ciphertext through platform preferences buys
  /// nothing and costs a round trip per read.
  servers('verqis_storage.json'),

  knownHosts('verqis_known_hosts.json'),

  trafficPolicy('verqis_policy.json'),

  settingsProfiles('verqis_profiles.json'),

  trustedNetworks('verqis_networks.json'),

  /// Outside the backup: other people's private keys are not part of what
  /// somebody agrees to move to another machine.
  issuedConfigs('verqis_issued.json'),

  staleAccesses('verqis_stale.json'),

  /// Fetched lists held back by the check of control routes. Outside the
  /// backup: the files they name stay on this device.
  listChecks('verqis_list_checks.json'),

  /// Encrypted: a set carries the header protection key.
  savedAwgSets('verqis_awg_sets.json'),

  savedXraySets('verqis_xray_sets.json'),

  /// Accepted provider rule sets, which go wherever the servers go.
  providerRules('verqis_provider_rules.json'),

  /// Outside the backup: a version not yet accepted is fetched again.
  receivedProviderRules('verqis_provider_rules_received.json'),

  proxyProfile('verqis_proxy.json'),

  /// Outside the backup: a token belongs to the agent set up on this machine.
  mcpAccess('verqis_mcp.json'),

  /// Outside the backup: a run is true only of one device on one network.
  awgTuning('verqis_awg_tuning.json'),

  /// Outside the backup it serves.
  webDav('verqis_webdav.json'),

  /// Apart from the servers' document, which is rewritten on every switch.
  iconImages('verqis_icons.json'),

  /// Outside the backup it guards.
  localCopies('verqis_copies.json'),

  /// Outside the backup: another device is another device to a provider.
  device('verqis_device.json'),

  /// Outside the backup: a Premium key opens the whole subscription.
  premium('verqis_premium.json'),

  /// Outside the backup: which mirrors answer is true of one network.
  gatewayMirrors('verqis_gateway.json');

  const EncryptedDocument(this.fileName);

  final String fileName;
}

/// Plain, outside the backup and outside the reset: not a secret, and a reset
/// that forgot it would take a second device slot of the subscription.
const String premiumInstallationFileName = 'verqis_installation';
