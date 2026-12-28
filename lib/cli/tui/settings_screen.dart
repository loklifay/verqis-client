import '../../core/result.dart';
import '../console_settings.dart';
import '../../data/settings/preference_reader.dart';
import '../../data/settings/session_preferences.dart';
import '../../domain/connection/dual_path_mode.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../domain/connection/mtu.dart';
import '../../domain/traffic/traffic_policy.dart';
import 'app.dart';
import 'screen.dart';
import 'terminal.dart';
import 'text.dart';

final class TuiSettingsScreen extends TuiScreen {
  TuiSettingsScreen(this.app);

  final TuiApp app;

  PreferenceReader _stored = const MapPreferences(<String, Object?>{});
  TrafficPolicy _policy = TrafficPolicy.empty;

  @override
  String get title =>
      '${app.strings.screenSettings} · '
      '${app.strings.screenConnection}';

  @override
  List<TuiRow> get rows => <TuiRow>[
    for (final (row, _) in _settings) row,
    TuiRow.blank,
    TuiRow.text(dim(app.strings.commonAppliesAfterReconnect)),
  ];

  /// Rows paired with actions, since conditional rows would shift indexes.
  List<(TuiRow, Future<void> Function())> get _settings =>
      <(TuiRow, Future<void> Function())>[
        (
          TuiRow(
            app.strings.connectionMtuTitle,
            value: storedMtu(_stored)?.toString() ?? dim(app.strings.commonOff),
          ),
          _askMtu,
        ),
        (
          TuiRow(app.strings.connectionIpv6Title, value: _ipv6Word),
          () => _set(
            ipv6Setting,
            _next(Ipv6Mode.values, storedIpv6Mode(_stored)).name,
          ),
        ),
        (
          TuiRow(
            app.strings.connectionLocalNetworkTitle,
            value: _switch(storedLocalNetworkBypass(_stored)),
          ),
          _toggleLocalNetwork,
        ),
        (
          TuiRow(
            app.strings.connectionReconnectTitle,
            value: _switch(storedReconnect(_stored)),
          ),
          () => _set(reconnectSetting, !storedReconnect(_stored)),
        ),
        (
          TuiRow(
            app.strings.connectionWaitForNetworkTitle,
            value: _switch(storedWaitForNetwork(_stored)),
          ),
          () => _set(waitForNetworkSetting, !storedWaitForNetwork(_stored)),
        ),
        (
          TuiRow(app.strings.connectionDualPathTitle, value: _dualPathWord),
          () => _set(
            dualPathSetting,
            _next(DualPathMode.values, storedDualPath(_stored)).wire,
          ),
        ),
        (
          TuiRow(
            app.strings.screenDpiBypass,
            value: _switch(storedDpiBypassEnabled(_stored)),
          ),
          () => _set(dpiBypassSetting, !storedDpiBypassEnabled(_stored)),
        ),
        if (storedDpiBypassEnabled(_stored))
          (
            TuiRow(
              app.strings.dpiBypassEverything,
              value: _switch(storedBypassEverything(_stored)),
            ),
            () => _set(
              dpiBypassEverythingSetting,
              !storedBypassEverything(_stored),
            ),
          ),
        (
          TuiRow(app.strings.screenKillSwitch, value: _killSwitchWord),
          _setKillSwitch,
        ),
        (
          TuiRow(app.strings.dnsSystemTitle, value: _switch(_policy.systemDns)),
          () => _set(systemDnsSetting, !_policy.systemDns),
        ),
      ];

  @override
  List<String> get hints => <String>[
    '[↵] ${app.strings.cliChange}',
    '[←] ${app.strings.commonClose}',
  ];

  @override
  Future<void> load() async {
    _stored = MapPreferences(app.workspace.preferences.read());
    final policy = await app.workspace.traffic.load();
    if (policy case Success(:final value)) _policy = value;
  }

  @override
  Future<TuiOutcome> press(TuiPress press) async {
    if (press.key != TuiKey.enter) return TuiOutcome.stay;
    final settings = _settings;
    if (cursor < settings.length) await settings[cursor].$2();
    return TuiOutcome.stay;
  }

  Future<void> _askMtu() async {
    final typed = await app.ask(
      app.strings.connectionMtuHeader,
      initial: storedMtu(_stored)?.toString() ?? '',
    );
    if (typed == null) return;
    if (typed.isEmpty) {
      if (await _set(mtuSetting, null)) {
        app.say(app.strings.connectionMtuCleared);
      }
      return;
    }
    final written = await writeConsoleSetting(
      app.workspace,
      mtuSetting,
      int.tryParse(typed) ?? typed,
    );
    await load();
    app.say(switch (written) {
      ConsoleSettingWritten() => app.strings.connectionMtuSaved,
      ConsoleSettingRefused() => '$minimumMtuIpv4–$maximumMtu',
      ConsoleSettingNotWritten() => red(app.strings.failureStorageWriteFailed),
    });
  }

  /// Under the strict kill switch the bypass comes on only with the mode
  /// softened, which is asked first, as the window asks.
  Future<void> _toggleLocalNetwork() async {
    final enabled = !storedLocalNetworkBypass(_stored);
    if (!enabled || _policy.killSwitch != KillSwitchMode.strict) {
      await _set(localNetworkSetting, enabled);
      return;
    }
    if (!await app.confirm(
      '${app.strings.killSwitchLocalNetworkConflict} '
      '${app.strings.trustedNetworksSoftensKillSwitchTitle}',
    )) {
      return;
    }
    await _setPair(KillSwitchMode.soft, localNetwork: true);
  }

  Future<void> _setPair(
    KillSwitchMode mode, {
    required bool localNetwork,
  }) async {
    final changed = await app.workspace.setKillSwitchAndLocalNetwork(
      mode,
      localNetwork: localNetwork,
    );
    await load();
    app.say(switch (changed) {
      Success() => _killSwitchWord,
      Failure() => red(app.strings.failureStorageWriteFailed),
    });
  }

  /// Lives in the traffic policy, not the settings document. The mode shown
  /// is the one on disk, whether the write went through or not.
  Future<void> _setKillSwitch() async {
    final mode = _next(KillSwitchMode.values, _policy.killSwitch);
    if (mode == KillSwitchMode.strict && storedLocalNetworkBypass(_stored)) {
      if (await app.confirm(
        '${app.strings.killSwitchLocalNetworkConflict} '
        '${app.strings.killSwitchStrictDropsLocalNetworkTitle}',
      )) {
        await _setPair(mode, localNetwork: false);
      }
      return;
    }
    switch (await app.workspace.traffic.update(
      (policy) => policy.copyWith(killSwitch: mode),
    )) {
      case Success(:final value):
        _policy = value;
        await app.workspace.tellTheWindow();
        app.say(_killSwitchWord);
      case Failure():
        await load();
        app.say(red(app.strings.failureStorageWriteFailed));
    }
  }

  /// Written as an agent writes it, so the two cannot drift apart. False when
  /// it was refused, which is said here.
  Future<bool> _set(ConsoleSetting setting, Object? value) async {
    final written = await writeConsoleSetting(app.workspace, setting, value);
    await load();
    switch (written) {
      case ConsoleSettingWritten():
        return true;
      case ConsoleSettingRefused(:final reason):
        app.say(reason);
      case ConsoleSettingNotWritten():
        app.say(red(app.strings.failureStorageWriteFailed));
    }
    return false;
  }

  String _switch(bool value) =>
      value ? green(app.strings.commonOn) : dim(app.strings.commonOff);

  String get _ipv6Word => switch (storedIpv6Mode(_stored)) {
    Ipv6Mode.block => app.strings.connectionIpv6Block,
    Ipv6Mode.bypass => app.strings.connectionIpv6Bypass,
    Ipv6Mode.tunnel => app.strings.connectionIpv6Tunnel,
  };

  String get _dualPathWord => switch (storedDualPath(_stored)) {
    DualPathMode.off => app.strings.connectionDualPathOff,
    DualPathMode.handover => app.strings.connectionDualPathHandover,
    DualPathMode.always => app.strings.connectionDualPathAlways,
  };

  String get _killSwitchWord => switch (_policy.killSwitch) {
    KillSwitchMode.off => dim(app.strings.killSwitchOff),
    KillSwitchMode.soft => app.strings.killSwitchSoft,
    KillSwitchMode.strict => yellow(app.strings.killSwitchStrict),
  };

  T _next<T>(List<T> values, T current) =>
      values[(values.indexOf(current) + 1) % values.length];
}
