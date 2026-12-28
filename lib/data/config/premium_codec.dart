import '../../core/errors.dart';
import '../../domain/server/premium_account.dart';
import '../../domain/server/subscription.dart';
import 'json_read.dart';
import 'subscription_codec.dart';

const String _account = 'account';
const String _plan = 'plan';
const String _endsAt = 'endsAt';
const String _activeDevices = 'activeDevices';
const String _maxDevices = 'maxDevices';
const String _countryList = 'countryList';
const String _code = 'code';
const String _name = 'name';
const String _flag = 'flag';
const String _protocols = 'protocols';
const String _issued = 'issued';
const String _downloadedAt = 'downloadedAt';
const String _kind = 'kind';
const String _installation = 'installation';
const String _os = 'os';
const String _gatewayUpdatedAt = 'portalUpdatedAt';
const String _renewable = 'renewable';
const String _support = 'support';
const String _telegram = 'telegram';
const String _email = 'email';
const String _website = 'website';
const String _websiteName = 'websiteName';
const String _interval = 'interval';
const String _launch = 'refreshesOnLaunch';
const String _country = 'country';
const String _protocol = 'protocol';
const String _accessExpiresAt = 'accessExpiresAt';
const String _issuedAt = 'issuedAt';
const String _updatedAt = 'updatedAt';
const String _failure = 'failure';
const String _view = 'view';

Map<String, Object?> encodePremium(PremiumSource source) => {
  _interval: source.interval.name,
  if (!source.refreshesOnLaunch) _launch: false,
  if (source.account case final account?) _account: _encodeAccount(account),
  _country: ?source.country,
  _protocol: source.protocol.wire,
  _accessExpiresAt: ?source.accessExpiresAt?.toUtc().toIso8601String(),
  _issuedAt: ?source.issuedAt?.toUtc().toIso8601String(),
  _updatedAt: ?source.updatedAt?.toUtc().toIso8601String(),
  _failure: ?source.failure?.name,
  if (source.view != premiumView) _view: encodeSubscriptionView(source.view),
};

Map<String, Object?> _encodeAccount(PremiumAccount account) => {
  _plan: ?account.plan,
  _endsAt: ?account.endsAt?.toUtc().toIso8601String(),
  _activeDevices: ?account.activeDevices,
  _maxDevices: ?account.maxDevices,
  _countryList: [
    for (final country in account.countries)
      <String, Object?>{
        _code: country.code,
        _name: country.name,
        _flag: ?country.flag,
        if (country.protocols.isNotEmpty) _protocols: [...country.protocols],
      },
  ],
  _issued: [
    for (final issue in account.issued)
      <String, Object?>{
        _code: issue.code,
        _name: ?issue.name,
        _downloadedAt: ?issue.downloadedAt?.toUtc().toIso8601String(),
        _gatewayUpdatedAt: ?issue.updatedAt?.toUtc().toIso8601String(),
        _kind: ?issue.kind,
        _installation: ?issue.installation,
        _os: ?issue.os,
      },
  ],
  if (account.renewable) _renewable: true,
  if (!account.support.isEmpty)
    _support: <String, Object?>{
      _telegram: ?account.support.telegram,
      _email: ?account.support.email,
      _website: ?account.support.website,
      _websiteName: ?account.support.websiteName,
    },
};

/// Null for a group that is not Premium. A group the web portal filled reads
/// as one with no device yet: its servers were country files.
PremiumSource? decodePremium(Map<String, Object?> json) {
  if (json.isEmpty) return null;
  final account = readObject(json, _account);
  return PremiumSource(
    interval: SubscriptionInterval.values.firstWhere(
      (value) => value.name == readString(json, _interval),
      orElse: () => SubscriptionInterval.hours12,
    ),
    refreshesOnLaunch: readBool(json, _launch) ?? true,
    account: account.isEmpty ? null : _decodeAccount(account),
    country: readString(json, _country),
    protocol:
        PremiumProtocol.fromWire(readString(json, _protocol)) ??
        PremiumProtocol.awg,
    accessExpiresAt: _time(json, _accessExpiresAt),
    issuedAt: _time(json, _issuedAt),
    updatedAt: _time(json, _updatedAt),
    failure: PremiumFailureReason.values
        .where((value) => value.name == readString(json, _failure))
        .firstOrNull,
    view: decodeSubscriptionView(readObject(json, _view), absent: premiumView),
  );
}

DateTime? _time(Map<String, Object?> json, String field) =>
    DateTime.tryParse(readString(json, field) ?? '')?.toLocal();

PremiumAccount _decodeAccount(Map<String, Object?> json) {
  final support = readObject(json, _support);
  return PremiumAccount(
    plan: readString(json, _plan),
    endsAt: _time(json, _endsAt),
    activeDevices: readInt(json, _activeDevices),
    maxDevices: readInt(json, _maxDevices),
    countries: [
      for (final country in readObjectList(json, _countryList))
        if ((readString(country, _code), readString(country, _name)) case (
          final code?,
          final name?,
        ))
          PremiumCountry(
            code: code,
            name: name,
            flag: readString(country, _flag),
            protocols: readStringList(country, _protocols),
          ),
    ],
    issued: [
      for (final issue in readObjectList(json, _issued))
        if (readString(issue, _code) case final code?)
          PremiumIssue(
            code: code,
            name: readString(issue, _name),
            downloadedAt: _time(issue, _downloadedAt),
            updatedAt: _time(issue, _gatewayUpdatedAt),
            kind: readString(issue, _kind),
            installation: readString(issue, _installation),
            os: readString(issue, _os),
          ),
    ],
    renewable: readBool(json, _renewable) ?? false,
    support: PremiumSupport(
      telegram: readString(support, _telegram),
      email: readString(support, _email),
      website: readString(support, _website),
      websiteName: readString(support, _websiteName),
    ),
  );
}
