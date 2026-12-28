import 'package:meta/meta.dart';

import '../core/result.dart';
import '../data/settings/preference_keys.dart';
import '../data/settings/preference_reader.dart';
import '../data/settings/session_preferences.dart';
import '../domain/connection/dual_path_mode.dart';
import '../domain/connection/ipv6_mode.dart';
import '../domain/connection/mtu.dart';
import '../domain/traffic/traffic_policy.dart';
import '../domain/traffic/traffic_rule.dart';
import 'workspace.dart';

/// A value, read from what the window writes and written where it reads it.
@immutable
sealed class ConsoleSetting {
  const ConsoleSetting(this.name, this.description);

  final String name;
  final String description;

  Object? valueIn(PreferenceReader preferences, TrafficPolicy policy);

  /// What the value may be, for a schema an agent reads.
  Map<String, Object?> get schema;
}

final class _Switch extends ConsoleSetting {
  const _Switch(super.name, super.description, this.read, {this.key});

  final bool Function(PreferenceReader preferences, TrafficPolicy policy) read;

  /// Null for a switch kept in the traffic policy.
  final String? key;

  @override
  Object? valueIn(PreferenceReader preferences, TrafficPolicy policy) =>
      read(preferences, policy);

  @override
  Map<String, Object?> get schema => const {'type': 'boolean'};
}

final class _Choice extends ConsoleSetting {
  const _Choice(super.name, super.description, this.key, this.words, this.read);

  final String key;
  final List<String> words;
  final String Function(PreferenceReader preferences) read;

  @override
  Object? valueIn(PreferenceReader preferences, TrafficPolicy policy) =>
      read(preferences);

  @override
  Map<String, Object?> get schema => {'type': 'string', 'enum': words};
}

final class _Mtu extends ConsoleSetting {
  const _Mtu() : super('mtu', 'The tunnel MTU; null measures it instead.');

  @override
  Object? valueIn(PreferenceReader preferences, TrafficPolicy policy) =>
      storedMtu(preferences);

  @override
  Map<String, Object?> get schema => const {
    'type': ['integer', 'null'],
    'minimum': minimumMtuIpv4,
    'maximum': maximumMtu,
  };
}

const ConsoleSetting mtuSetting = _Mtu();

final ConsoleSetting ipv6Setting = _Choice(
  'ipv6',
  'What IPv6 does while the tunnel is up.',
  ipv6Key,
  [for (final mode in Ipv6Mode.values) mode.name],
  (preferences) => storedIpv6Mode(preferences).name,
);

final ConsoleSetting localNetworkSetting = _Switch(
  'localNetworkBypass',
  'The local network is reached past the tunnel.',
  (preferences, _) => storedLocalNetworkBypass(preferences),
  key: localNetworkKey,
);

final ConsoleSetting reconnectSetting = _Switch(
  'reconnectOnNetworkChange',
  'The tunnel is raised again when the network changes.',
  (preferences, _) => storedReconnect(preferences),
  key: reconnectKey,
);

final ConsoleSetting waitForNetworkSetting = _Switch(
  'waitForNetwork',
  'A tunnel started without a network waits for one.',
  (preferences, _) => storedWaitForNetwork(preferences),
  key: waitForNetworkKey,
);

final ConsoleSetting dualPathSetting = _Choice(
  'dualPath',
  'A second channel beside the first.',
  dualPathKey,
  [for (final mode in DualPathMode.values) mode.wire],
  (preferences) => storedDualPath(preferences).wire,
);

final ConsoleSetting dpiBypassSetting = _Switch(
  'dpiBypass',
  'Names past the tunnel are written so a filter cannot read them.',
  (preferences, _) => storedDpiBypassEnabled(preferences),
  key: dpiBypassEnabledKey,
);

final ConsoleSetting dpiBypassEverythingSetting = _Switch(
  'dpiBypassEverything',
  'Everything past the tunnel is written that way, not only named services.',
  (preferences, _) => storedBypassEverything(preferences),
  key: dpiBypassEverythingKey,
);

final ConsoleSetting systemDnsSetting = _Switch(
  'systemDns',
  'Names are asked of the network instead of the tunnel.',
  (_, policy) => policy.systemDns,
);

/// What an agent may change. The kill switch and the local network bypass that
/// strict mode excludes are the terminal's alone.
final List<ConsoleSetting> consoleSettings = [
  mtuSetting,
  ipv6Setting,
  localNetworkSetting,
  reconnectSetting,
  waitForNetworkSetting,
  dualPathSetting,
  dpiBypassSetting,
  dpiBypassEverythingSetting,
  systemDnsSetting,
];

/// A rule typed on one line, read as an import reads it: a name takes what is
/// under it along.
RuleKind ruleKindTypedAs(String value) =>
    normalizeRuleValue(RuleKind.ip, value) != null
    ? RuleKind.ip
    : RuleKind.zone;

ConsoleSetting? consoleSettingNamed(String? name) {
  for (final setting in consoleSettings) {
    if (setting.name == name) return setting;
  }
  return null;
}

/// What became of a value handed to [writeConsoleSetting].
sealed class ConsoleSettingWrite {
  const ConsoleSettingWrite();
}

/// On disk, and the window told.
final class ConsoleSettingWritten extends ConsoleSettingWrite {
  const ConsoleSettingWritten();
}

/// The value is not one the setting takes. [reason] is said to an agent as is.
final class ConsoleSettingRefused extends ConsoleSettingWrite {
  const ConsoleSettingRefused(this.reason);

  final String reason;
}

/// A value it takes, which the disk did not keep.
final class ConsoleSettingNotWritten extends ConsoleSettingWrite {
  const ConsoleSettingNotWritten();
}

/// Writes a setting and tells the window.
Future<ConsoleSettingWrite> writeConsoleSetting(
  CliWorkspace workspace,
  ConsoleSetting setting,
  Object? value,
) async {
  final bool written;
  switch (setting) {
    case _Mtu():
      if (value == null) {
        written = workspace.preferences.update(
          (entries) => entries.remove(mtuKey),
        );
      } else if (value is int && isMtuSetting(value)) {
        written = workspace.preferences.update(
          (entries) => entries[mtuKey] = value,
        );
      } else {
        return const ConsoleSettingRefused(
          'mtu is null or a whole number from $minimumMtuIpv4 to $maximumMtu',
        );
      }
    case _Choice(:final key, :final words, :final name):
      if (value is! String || !words.contains(value)) {
        return ConsoleSettingRefused('$name is one of ${words.join(', ')}');
      }
      written = workspace.preferences.update((entries) => entries[key] = value);
    case _Switch(:final key, :final name):
      if (value is! bool) {
        return ConsoleSettingRefused('$name is true or false');
      }
      if (setting == localNetworkSetting && value) {
        switch (await workspace.traffic.load()) {
          case Success(value: TrafficPolicy(killSwitch: KillSwitchMode.strict)):
            return ConsoleSettingRefused(
              '$name cannot be on under the strict kill switch, which only '
              'the terminal or the window may soften',
            );
          case Success():
            break;
          case Failure():
            return const ConsoleSettingNotWritten();
        }
      }
      if (key != null) {
        written = workspace.preferences.update(
          (entries) => entries[key] = value,
        );
      } else {
        final saved = await workspace.traffic.update(
          (policy) => policy.copyWith(systemDns: value),
        );
        written = saved is Success;
      }
  }
  if (!written) return const ConsoleSettingNotWritten();
  await workspace.tellTheWindow();
  return const ConsoleSettingWritten();
}
