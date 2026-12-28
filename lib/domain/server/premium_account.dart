import 'package:meta/meta.dart';

import '../../core/collections.dart';
import '../../core/text/keyboard_layout.dart';
import '../icons/chosen_icon.dart';

/// What the gateway issues this device, named `awg` and `vless`.
enum PremiumProtocol {
  awg('awg', 'amnezia-awg'),
  vless('vless', 'amnezia-xray');

  const PremiumProtocol(this.wire, this.container);

  final String wire;

  /// The one container an issued config of it holds.
  final String container;

  static PremiumProtocol? fromWire(String? wire) =>
      values.where((protocol) => protocol.wire == wire).firstOrNull;
}

@immutable
final class PremiumCountry {
  const PremiumCountry({
    required this.code,
    required this.name,
    this.flag,
    this.protocols = const <String>[],
  });

  /// Opaque, as the gateway gives it: `de-fra` names a city, and it is sent
  /// back whole.
  final String code;
  final String name;

  /// The country whose flag it flies, when the gateway names one.
  final String? flag;
  final List<String> protocols;

  /// Lower-case two letters for the flag: the gateway's own, or the code up
  /// to its dash.
  String get flagCode => (flag ?? code.split('-').first).toLowerCase();

  /// The protocols of this country that this app can be issued, in the
  /// gateway's order, both when it lists none.
  List<PremiumProtocol> get issuable {
    final named = [
      for (final protocol in protocols) ?PremiumProtocol.fromWire(protocol),
    ];
    return named.isEmpty && protocols.isEmpty ? PremiumProtocol.values : named;
  }

  @override
  bool operator ==(Object other) =>
      other is PremiumCountry &&
      other.code == code &&
      other.name == name &&
      other.flag == flag &&
      listsEqual(other.protocols, protocols);

  @override
  int get hashCode => Object.hash(code, name, flag, Object.hashAll(protocols));
}

/// By name or code. A query typed on the other keyboard layout finds what it
/// would have found typed on the right one.
List<PremiumCountry> searchPremiumCountries(
  List<PremiumCountry> countries,
  String query,
) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return countries;
  for (final reading in [needle, ...otherLayoutReadings(needle)]) {
    final found = [
      for (final country in countries)
        if (country.name.toLowerCase().contains(reading) ||
            country.code.toLowerCase().contains(reading))
          country,
    ];
    if (found.isNotEmpty) return found;
  }
  return const <PremiumCountry>[];
}

/// An access the subscription has handed out, to this app or any other.
@immutable
final class PremiumIssue {
  const PremiumIssue({
    required this.code,
    this.name,
    this.downloadedAt,
    this.updatedAt,
    this.kind,
    this.installation,
    this.os,
  });

  final String code;
  final String? name;
  final DateTime? downloadedAt;

  /// When the gateway last rebuilt the access on its side, as when the
  /// server's address changed. A file downloaded before then is stale.
  final DateTime? updatedAt;

  /// `gateway_account` is an installation of an app, `country_config` is a
  /// country's file, as for a router.
  final String? kind;

  /// The installation a device is. A country's file carries one too.
  final String? installation;
  final String? os;

  bool get isDevice => kind == 'gateway_account';

  bool get isCountryConfig => kind == 'country_config';

  bool get isStale => switch ((updatedAt, downloadedAt)) {
    (final updated?, final downloaded?) => updated.isAfter(downloaded),
    _ => false,
  };

  @override
  bool operator ==(Object other) =>
      other is PremiumIssue &&
      other.code == code &&
      other.name == name &&
      other.downloadedAt == downloadedAt &&
      other.updatedAt == updatedAt &&
      other.kind == kind &&
      other.installation == installation &&
      other.os == os;

  @override
  int get hashCode =>
      Object.hash(code, name, downloadedAt, updatedAt, kind, installation, os);
}

/// Whom a country's file was handed to, as named on this device: the gateway
/// keeps no name for it.
@immutable
final class PremiumFileLabel {
  const PremiumFileLabel({required this.name, this.icon});

  final String name;
  final ChosenIcon? icon;

  @override
  bool operator ==(Object other) =>
      other is PremiumFileLabel && other.name == name && other.icon == icon;

  @override
  int get hashCode => Object.hash(name, icon);
}

/// Where the subscription's owner is told to ask for help, each may be absent.
@immutable
final class PremiumSupport {
  const PremiumSupport({
    this.telegram,
    this.email,
    this.website,
    this.websiteName,
  });

  final String? telegram;
  final String? email;
  final String? website;
  final String? websiteName;

  bool get isEmpty => telegram == null && email == null && website == null;

  @override
  bool operator ==(Object other) =>
      other is PremiumSupport &&
      other.telegram == telegram &&
      other.email == email &&
      other.website == website &&
      other.websiteName == websiteName;

  @override
  int get hashCode => Object.hash(telegram, email, website, websiteName);
}

/// The subscription as the gateway last described it.
@immutable
final class PremiumAccount {
  const PremiumAccount({
    this.plan,
    this.endsAt,
    this.activeDevices,
    this.maxDevices,
    this.countries = const <PremiumCountry>[],
    this.issued = const <PremiumIssue>[],
    this.renewable = false,
    this.support = const PremiumSupport(),
  });

  final String? plan;
  final DateTime? endsAt;
  final int? activeDevices;
  final int? maxDevices;
  final List<PremiumCountry> countries;
  final List<PremiumIssue> issued;

  /// The gateway offers a renewal link.
  final bool renewable;
  final PremiumSupport support;

  bool get devicesExhausted => switch ((activeDevices, maxDevices)) {
    (final int active, final int max) => active >= max,
    _ => false,
  };

  PremiumCountry? countryWithCode(String? code) =>
      countries.where((country) => country.code == code).firstOrNull;

  /// The places under each flag, as the gateway names them: one flag may fly
  /// over several, as two coasts of one country.
  Map<String, String> get namesByFlag {
    final names = <String, List<String>>{};
    for (final country in countries) {
      (names[country.flagCode] ??= []).add(country.name);
    }
    return {
      for (final MapEntry(:key, :value) in names.entries) key: value.join(', '),
    };
  }

  List<PremiumIssue> get devices => [
    for (final issue in issued)
      if (issue.isDevice) issue,
  ];

  @override
  bool operator ==(Object other) =>
      other is PremiumAccount &&
      other.plan == plan &&
      other.endsAt == endsAt &&
      other.activeDevices == activeDevices &&
      other.maxDevices == maxDevices &&
      listsEqual(other.countries, countries) &&
      listsEqual(other.issued, issued) &&
      other.renewable == renewable &&
      other.support == support;

  @override
  int get hashCode => Object.hash(
    plan,
    endsAt,
    activeDevices,
    maxDevices,
    Object.hashAll(countries),
    Object.hashAll(issued),
    renewable,
    support,
  );
}
