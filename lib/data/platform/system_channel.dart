import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:meta/meta.dart';
import 'package:flutter/services.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/connection/start_guard.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/server/subscription_reminders.dart';
import '../config/json_read.dart';
import '../network/trusted_networks_codec.dart';
import 'channel_missing.dart';
import 'linux_applications.dart';
import 'pigeon/system.g.dart';
import 'user_check.dart';
import 'pigeon/system.g.dart' as pigeon show packageChanges, powerSaving;

const AppLogger _logger = AppLogger('system');

const String _channelName = 'io.verqis.client/system';

/// Starts a program that outlives the call: a file manager, a settings page.
typedef ProgramLauncher = Future<void> Function(
  String executable,
  List<String> arguments,
);

Future<void> _launchDetached(String executable, List<String> arguments) =>
    Process.start(executable, arguments, mode: ProcessStartMode.detached);

/// False where the program could not be started.
Future<bool> _launchQuietly(
  ProgramLauncher launch,
  String executable,
  List<String> arguments,
) async {
  try {
    await launch(executable, arguments);
    return true;
  } on ProcessException catch (error) {
    // The exception repeats the arguments, and they name the user's program.
    _logger.warning('$executable did not start: error ${error.errorCode}');
    return false;
  }
}

@immutable
final class InstalledApp {
  const InstalledApp({
    required this.packageName,
    required this.name,
    required this.hasIcon,
    required this.isLaunchable,
    required this.isSystem,
    this.uid,
    this.firstInstalled,
  });

  final String packageName;

  /// Null when the label is the package name, shown in monospace instead.
  final String? name;

  final bool hasIcon;
  final bool isLaunchable;

  /// Part of the firmware, or an update over it.
  final bool isSystem;

  /// The Android uid the VPN filters by, shared within a shared user.
  final int? uid;

  /// Android only. An update keeps it, an install after removal resets it.
  final DateTime? firstInstalled;

  String get label => name ?? packageName;

  @override
  bool operator ==(Object other) =>
      other is InstalledApp && other.packageName == packageName;

  @override
  int get hashCode => packageName.hashCode;
}

typedef UidTraffic = ({int uid, int received, int sent});

/// [rows] summed over the Android [networkTypes] that answered.
typedef UidTrafficReading = ({Set<int> networkTypes, List<UidTraffic> rows});

/// The «blocked» answers name the switch to turn on by hand: Android 13
/// replaced the location permission with nearby devices.
enum NetworkNamesAnswer {
  granted,
  refused,
  nearbyDevicesBlocked,
  locationBlocked,
}

/// [blocked] is the system no longer asking: only its settings page grants it.
enum LocalNetworkAnswer { granted, refused, blocked }

@immutable
final class DeviceTraits {
  const DeviceTraits({
    required this.isTelevision,
    required this.hasCamera,
    required this.opensDocuments,
    required this.createsDocuments,
    required this.supportsIkev2,
  });

  /// Nothing missing beyond what the platform itself already rules out.
  static const DeviceTraits assumed = DeviceTraits(
    isTelevision: false,
    hasCamera: true,
    opensDocuments: true,
    createsDocuments: true,
    supportsIkev2: true,
  );

  final bool isTelevision;
  final bool hasCamera;

  /// A television answers the document picker with a stub.
  final bool opensDocuments;

  /// Without a picker to save with, a file goes straight to Downloads.
  final bool createsDocuments;

  /// Android 13 and up with IPsec tunnels, where the system raises IKEv2.
  final bool supportsIkev2;

  @override
  bool operator ==(Object other) =>
      other is DeviceTraits &&
      other.isTelevision == isTelevision &&
      other.hasCamera == hasCamera &&
      other.opensDocuments == opensDocuments &&
      other.createsDocuments == createsDocuments &&
      other.supportsIkev2 == supportsIkev2;

  @override
  int get hashCode => Object.hash(
    isTelevision,
    hasCamera,
    opensDocuments,
    createsDocuments,
    supportsIkev2,
  );
}

/// What opening an IKEv2 access's certificates said.
enum Ikev2Check { ok, wrongPassword, notRsa, unreadable, caUnreadable }

/// The strict split tunnelling self-check: a socket bound to the tunnel
/// interface reaches out. [tunnelUp] is whether a tunnel network was there to
/// bind to, [exitAddress] the public address the far end saw.
@immutable
class TunnelLeakProbe {
  const TunnelLeakProbe({required this.tunnelUp, this.exitAddress});

  static const TunnelLeakProbe noTunnel = TunnelLeakProbe(tunnelUp: false);

  final bool tunnelUp;
  final String? exitAddress;

  bool get reached => exitAddress != null;

  @override
  bool operator ==(Object other) =>
      other is TunnelLeakProbe &&
      other.tunnelUp == tunnelUp &&
      other.exitAddress == exitAddress;

  @override
  int get hashCode => Object.hash(tunnelUp, exitAddress);
}

abstract interface class SystemChannel {
  Future<DeviceTraits> deviceTraits();

  Future<List<InstalledApp>> installedApps();

  /// The store's package each of [packages] came from, at a call to the system
  /// apiece. One the system does not say it of is absent.
  Future<Map<String, String>> installersOf(List<String> packages);

  /// PNG bytes, [size] pixels a side.
  Future<Uint8List?> appIcon(String packageName, {int size});

  /// The name the file got in Downloads, null when the storage permission was
  /// refused. Only where [DeviceTraits.createsDocuments] is false.
  Future<String?> saveToDownloads(String fileName, Uint8List bytes);

  /// Where always-on and blocking without a VPN live. False where there is
  /// none.
  Future<bool> openVpnSettings();

  /// The network under any tunnel, null with the radios off or no answer.
  Future<ObservedNetwork?> currentNetwork();

  /// Whether a name can be had at all: false from Android 13, where the SSID
  /// needs a location permission this build no longer asks for and the nearby
  /// permission it does ask for carries none.
  Future<bool> networkNamesSupported();

  /// Only decides whether a network is listed by its name or by its subnet.
  Future<bool> networkNamesGranted();

  Future<NetworkNamesAnswer> requestNetworkNames();

  /// The process's own sockets to the LAN, which Android 17 shuts to an app
  /// targeting it, true wherever nothing is asked.
  Future<bool> localNetworkGranted();

  Future<LocalNetworkAnswer> requestLocalNetwork();

  /// False where there is no such page.
  Future<bool> openAppSettings();

  /// Where [app] lives: its page in the system settings for a package, its
  /// file in the file manager for a program. False where nothing opened.
  Future<bool> showApp(String app);

  /// True where there is no such optimisation.
  Future<bool> batteryExempt();

  /// The answer arrives on returning to the app, this only says whether a
  /// screen opened.
  Future<bool> requestBatteryExemption();

  /// Whether this app is the one the developer settings name for mock
  /// locations.
  Future<bool> mockLocationAllowed();

  /// Where that choice is made, false where there is no such page.
  Future<bool> openDeveloperSettings();

  /// Base64 as the config keeps them, null where nothing could open them.
  Future<Ikev2Check?> checkIkev2({
    String? bundle,
    String bundlePassword = '',
    String? serverCa,
  });

  /// Out of screenshots, recordings and the task switcher. False where the
  /// platform refused it. Android keeps it for a window yet to come.
  Future<bool> setSecureScreen({required bool enabled});

  /// Depends on the Windows build, not only on the platform.
  Future<bool> secureScreenSupported();

  /// Whether the system can ask who is at the device: a fingerprint, a face
  /// or the code of its own lock.
  Future<bool> userCheckSupported();

  /// Asks in the system's own window, which shows [reason].
  Future<UserCheck> checkUser(String reason);

  /// The window at full brightness, for a code another camera reads. False
  /// where there is no window or no such control.
  Future<bool> setBrightScreen({required bool enabled});

  /// Kept on the platform side: the receiver of other apps' commands runs with
  /// no Dart isolate, and the tunnel in a third process.
  Future<bool> setExternalControl({
    required bool enabled,
    required String secret,
  });

  /// Whether the platform kept it. Its boot receiver brings the tunnel back
  /// with no Dart isolate to ask.
  Future<bool> setAutoConnect({required bool enabled});

  /// Null where the platform keeps none, and the application shows them itself.
  /// Otherwise the keys of those it was not allowed to show, each handed over
  /// once.
  Future<List<String>?> setSubscriptionReminders(
    List<SubscriptionReminder> reminders,
  );

  /// Percent, null where there is no home screen widget. What a widget placed
  /// from now on starts with, each one's configure screen edits its own.
  Future<int?> widgetTransparency();

  /// Whether it was written, null where there is no widget. Every widget
  /// placed already takes it too.
  Future<bool?> setWidgetTransparency(int percent);

  /// Whether a home screen widget stands anywhere. Its larger faces list the
  /// servers of the group, which the session then has to carry.
  Future<bool> widgetPlaced();

  /// A null code is the device language, null where the system keeps none.
  Future<({String? languageCode})?> appLanguage();

  /// For what the platform draws without Flutter: the notification, the
  /// widget, the permission dialog.
  Future<bool> setAppLanguage(String? languageCode);

  /// False where the launcher entry is not the app's to choose.
  Future<bool> setLauncherIcon(String alias);

  /// For what the system draws before the first frame. [brightness] null
  /// follows the system, false where the system keeps no mode per app.
  Future<bool> setNightMode(Brightness? brightness);

  /// A launcher icon is fixed at build time, so a drawn palette can only be
  /// pinned beside it. False where the launcher takes no shortcuts.
  Future<bool> pinIconShortcut(Uint8List icon, String label);

  /// A `verqis://` command on the home screen, run without a question. [id]
  /// pinned again updates it. False where the launcher takes no shortcuts.
  Future<bool> pinCommandShortcut(String id, String link, String label);

  /// An application on the home screen that raises [serverId], waits for the
  /// session and then opens [packageName]. False where the launcher takes no
  /// shortcuts.
  Future<bool> pinOpenAppShortcut(
    String id,
    String serverId,
    String packageName,
    String label,
  );

  /// Labels by the id a command was pinned with, the unpinned ones passed over.
  /// False where a pinned one kept its label.
  Future<bool> renameCommandShortcuts(Map<String, String> labels);

  /// Empty where the system keeps no such record.
  Future<List<ProcessExit>> processExits({required DateTime since});

  /// Binds a socket to the tunnel interface and reads back the address the far
  /// end saw, the strict split tunnelling self-check. [TunnelLeakProbe.noTunnel]
  /// where there is no tunnel to bind to or no such platform.
  Future<TunnelLeakProbe> probeTunnelLeak();

  /// Without it [uidTraffic] sees only this app.
  Future<bool> usageAccessGranted();

  /// False where there is no such page.
  Future<bool> openUsageAccessSettings();

  /// Bytes by uid on Wi-Fi and mobile since [start], without this app's own.
  /// Empty where the system keeps no such record.
  Future<UidTrafficReading> uidTraffic({required DateTime start});

  /// The package each install, removal or update names. Listened to once:
  /// a second listener takes the platform's stream from the first. Silent
  /// where the system does not tell.
  Stream<String> packageChanges();

  /// Whether the system saves power, now and at each change, silent where
  /// the system does not say.
  Stream<bool> powerSaving();
}

/// «No» by default, a platform that can do one overrides it.
abstract base class SystemChannelDefaults implements SystemChannel {
  const SystemChannelDefaults();

  @override
  Stream<String> packageChanges() => const Stream.empty();

  @override
  Stream<bool> powerSaving() => const Stream.empty();

  @override
  Future<Map<String, String>> installersOf(List<String> packages) async =>
      const {};

  @override
  Future<DeviceTraits> deviceTraits() async => DeviceTraits.assumed;

  @override
  Future<String?> saveToDownloads(String fileName, Uint8List bytes) =>
      Future.error(const PlatformFailure(PlatformFailureReason.channelMissing));

  @override
  Future<bool> openVpnSettings() async => false;

  @override
  Future<ObservedNetwork?> currentNetwork() async => null;

  @override
  Future<bool> networkNamesSupported() async => false;

  @override
  Future<bool> networkNamesGranted() async => false;

  @override
  Future<NetworkNamesAnswer> requestNetworkNames() async =>
      NetworkNamesAnswer.refused;

  @override
  Future<bool> localNetworkGranted() async => true;

  @override
  Future<LocalNetworkAnswer> requestLocalNetwork() async =>
      LocalNetworkAnswer.granted;

  @override
  Future<bool> openAppSettings() async => false;

  @override
  Future<bool> showApp(String app) async => false;

  @override
  Future<bool> batteryExempt() async => true;

  @override
  Future<bool> requestBatteryExemption() async => false;

  @override
  Future<bool> mockLocationAllowed() async => false;

  @override
  Future<bool> openDeveloperSettings() async => false;

  @override
  Future<Ikev2Check?> checkIkev2({
    String? bundle,
    String bundlePassword = '',
    String? serverCa,
  }) async => null;

  @override
  Future<bool> setSecureScreen({required bool enabled}) async => false;

  @override
  Future<bool> setBrightScreen({required bool enabled}) async => false;

  @override
  Future<bool> secureScreenSupported() async => false;

  @override
  Future<bool> userCheckSupported() async => false;

  @override
  Future<UserCheck> checkUser(String reason) async => UserCheck.unavailable;

  @override
  Future<bool> setExternalControl({
    required bool enabled,
    required String secret,
  }) async => false;

  @override
  Future<bool> setAutoConnect({required bool enabled}) async => false;

  @override
  Future<List<String>?> setSubscriptionReminders(
    List<SubscriptionReminder> reminders,
  ) async => null;

  @override
  Future<int?> widgetTransparency() async => null;

  @override
  Future<bool?> setWidgetTransparency(int percent) async => null;

  @override
  Future<bool> widgetPlaced() async => false;

  @override
  Future<({String? languageCode})?> appLanguage() async => null;

  @override
  Future<bool> setAppLanguage(String? languageCode) async => false;

  @override
  Future<bool> setLauncherIcon(String alias) async => false;

  @override
  Future<bool> setNightMode(Brightness? brightness) async => false;

  @override
  Future<bool> pinIconShortcut(Uint8List icon, String label) async => false;

  @override
  Future<bool> pinCommandShortcut(String id, String link, String label) async =>
      false;

  @override
  Future<bool> pinOpenAppShortcut(
    String id,
    String serverId,
    String packageName,
    String label,
  ) async => false;

  @override
  Future<bool> renameCommandShortcuts(Map<String, String> labels) async => true;

  @override
  Future<List<ProcessExit>> processExits({required DateTime since}) async =>
      const <ProcessExit>[];

  @override
  Future<TunnelLeakProbe> probeTunnelLeak() async => TunnelLeakProbe.noTunnel;

  @override
  Future<bool> usageAccessGranted() async => false;

  @override
  Future<bool> openUsageAccessSettings() async => false;

  @override
  Future<UidTrafficReading> uidTraffic({required DateTime start}) async =>
      (networkTypes: const <int>{}, rows: const <UidTraffic>[]);
}

final class AndroidSystemChannel extends SystemChannelDefaults {
  AndroidSystemChannel({SystemHostApi? api}) : _api = api ?? SystemHostApi();

  final SystemHostApi _api;

  Future<T> _call<T>(
    String method,
    Future<T> Function(SystemHostApi) call,
  ) async {
    try {
      return await call(_api);
    } on PlatformException catch (error, stackTrace) {
      if (isChannelMissing(error)) {
        _logger.warning('System channel is missing', error, stackTrace);
        throw const PlatformFailure(PlatformFailureReason.channelMissing);
      }
      _logger.warning('System call $method failed', error, stackTrace);
      throw const PlatformFailure(PlatformFailureReason.callFailed);
    }
  }

  @override
  Future<DeviceTraits> deviceTraits() async {
    final traits = await _call('deviceTraits', (api) => api.deviceTraits());
    return DeviceTraits(
      isTelevision: traits.television,
      hasCamera: traits.camera,
      opensDocuments: traits.opensDocuments,
      createsDocuments: traits.createsDocuments,
      supportsIkev2: traits.ikev2,
    );
  }

  @override
  Future<Map<String, String>> installersOf(List<String> packages) =>
      _call('installersOf', (api) => api.installersOf(packages));

  @override
  Future<List<InstalledApp>> installedApps() async => [
    for (final app in await _call(
      'installedApps',
      (api) => api.installedApps(),
    ))
      InstalledApp(
        packageName: app.packageName,
        name: app.name,
        hasIcon: app.hasIcon,
        isLaunchable: app.launchable,
        isSystem: app.system,
        uid: app.uid,
        firstInstalled: switch (app.firstInstalled) {
          final int millis => DateTime.fromMillisecondsSinceEpoch(
            millis,
            isUtc: true,
          ),
          null => null,
        },
      ),
  ];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) =>
      _call('appIcon', (api) => api.appIcon(packageName, size));

  @override
  Future<String?> saveToDownloads(String fileName, Uint8List bytes) =>
      _call('saveToDownloads', (api) => api.saveToDownloads(fileName, bytes));

  @override
  Stream<String> packageChanges() => pigeon.packageChanges();

  @override
  Stream<bool> powerSaving() => pigeon.powerSaving();

  @override
  Future<bool> pinIconShortcut(Uint8List icon, String label) =>
      _call('pinIconShortcut', (api) => api.pinIconShortcut(icon, label));

  @override
  Future<bool> pinCommandShortcut(String id, String link, String label) =>
      _call(
        'pinCommandShortcut',
        (api) => api.pinCommandShortcut(id, link, label),
      );

  @override
  Future<bool> pinOpenAppShortcut(
    String id,
    String serverId,
    String packageName,
    String label,
  ) => _call(
    'pinOpenAppShortcut',
    (api) => api.pinOpenAppShortcut(id, serverId, packageName, label),
  );

  @override
  Future<bool> renameCommandShortcuts(Map<String, String> labels) => _call(
    'renameCommandShortcuts',
    (api) => api.renameCommandShortcuts(labels),
  );

  @override
  Future<bool> openVpnSettings() =>
      _call('openVpnSettings', (api) => api.openVpnSettings());

  @override
  Future<ObservedNetwork?> currentNetwork() async {
    final network = await _call(
      'currentNetwork',
      (api) => api.currentNetwork(),
    );
    if (network == null) return null;
    return decodeObservedNetwork(<String, Object?>{
      NetworkKeys.transport: network.transport,
      NetworkKeys.subnet: network.subnet,
      NetworkKeys.gateway: network.gateway,
      NetworkKeys.name: network.name,
      NetworkKeys.metered: network.metered,
    });
  }

  @override
  Future<bool> networkNamesSupported() =>
      _call('networkNamesSupported', (api) => api.networkNamesSupported());

  @override
  Future<bool> networkNamesGranted() =>
      _call('networkNamesGranted', (api) => api.networkNamesGranted());

  @override
  Future<NetworkNamesAnswer> requestNetworkNames() async => switch (await _call(
    'requestNetworkNames',
    (api) => api.requestNetworkNames(),
  )) {
    NetworkNamesAnswerMessage.granted => NetworkNamesAnswer.granted,
    NetworkNamesAnswerMessage.refused => NetworkNamesAnswer.refused,
    NetworkNamesAnswerMessage.nearbyDevicesBlocked =>
      NetworkNamesAnswer.nearbyDevicesBlocked,
    NetworkNamesAnswerMessage.locationBlocked =>
      NetworkNamesAnswer.locationBlocked,
  };

  @override
  Future<bool> localNetworkGranted() =>
      _call('localNetworkGranted', (api) => api.localNetworkGranted());

  @override
  Future<LocalNetworkAnswer> requestLocalNetwork() async => switch (await _call(
    'requestLocalNetwork',
    (api) => api.requestLocalNetwork(),
  )) {
    LocalNetworkAnswerMessage.granted => LocalNetworkAnswer.granted,
    LocalNetworkAnswerMessage.refused => LocalNetworkAnswer.refused,
    LocalNetworkAnswerMessage.blocked => LocalNetworkAnswer.blocked,
  };

  @override
  Future<bool> openAppSettings() =>
      _call('openAppSettings', (api) => api.openAppSettings());

  @override
  Future<bool> showApp(String app) =>
      _call('openAppDetails', (api) => api.openAppDetails(app));

  @override
  Future<bool> batteryExempt() =>
      _call('batteryExempt', (api) => api.batteryExempt());

  @override
  Future<bool> requestBatteryExemption() =>
      _call('requestBatteryExemption', (api) => api.requestBatteryExemption());

  @override
  Future<bool> mockLocationAllowed() =>
      _call('mockLocationAllowed', (api) => api.mockLocationAllowed());

  @override
  Future<bool> openDeveloperSettings() =>
      _call('openDeveloperSettings', (api) => api.openDeveloperSettings());

  @override
  Future<Ikev2Check?> checkIkev2({
    String? bundle,
    String bundlePassword = '',
    String? serverCa,
  }) async => switch (await _call(
    'checkIkev2',
    (api) => api.checkIkev2(bundle, bundlePassword, serverCa),
  )) {
    Ikev2CheckMessage.ok => Ikev2Check.ok,
    Ikev2CheckMessage.wrongPassword => Ikev2Check.wrongPassword,
    Ikev2CheckMessage.notRsa => Ikev2Check.notRsa,
    Ikev2CheckMessage.unreadable => Ikev2Check.unreadable,
    Ikev2CheckMessage.caUnreadable => Ikev2Check.caUnreadable,
  };

  /// The plugin answers false with no window, and applies it to the next.
  @override
  Future<bool> setSecureScreen({required bool enabled}) async {
    await _call('setSecureScreen', (api) => api.setSecureScreen(enabled));
    return true;
  }

  @override
  Future<bool> setBrightScreen({required bool enabled}) =>
      _call('setBrightScreen', (api) => api.setBrightScreen(enabled));

  @override
  Future<bool> secureScreenSupported() async => true;

  @override
  Future<bool> userCheckSupported() =>
      _call('userCheckSupported', (api) => api.userCheckSupported());

  @override
  Future<UserCheck> checkUser(String reason) async =>
      switch (await _call('checkUser', (api) => api.checkUser(reason))) {
        UserCheckMessage.confirmed => UserCheck.confirmed,
        UserCheckMessage.refused => UserCheck.refused,
        UserCheckMessage.unavailable => UserCheck.unavailable,
      };

  @override
  Future<bool> setLauncherIcon(String alias) async {
    await _call('setLauncherIcon', (api) => api.setLauncherIcon(alias));
    return true;
  }

  @override
  Future<bool> setNightMode(Brightness? brightness) => _call(
    'setNightMode',
    (api) => api.setNightMode(switch (brightness) {
      null => NightModeMessage.followSystem,
      Brightness.light => NightModeMessage.light,
      Brightness.dark => NightModeMessage.dark,
    }),
  );

  @override
  Future<TunnelLeakProbe> probeTunnelLeak() async {
    final probe = await _call(
      'probeTunnelLeak',
      (api) => api.probeTunnelLeak(),
    );
    if (probe == null) return TunnelLeakProbe.noTunnel;
    final exit = probe.exitAddress;
    return TunnelLeakProbe(
      tunnelUp: true,
      exitAddress: exit != null && exit.isNotEmpty ? exit : null,
    );
  }

  @override
  Future<bool> usageAccessGranted() =>
      _call('usageAccessGranted', (api) => api.usageAccessGranted());

  @override
  Future<bool> openUsageAccessSettings() =>
      _call('openUsageAccessSettings', (api) => api.openUsageAccessSettings());

  @override
  Future<UidTrafficReading> uidTraffic({required DateTime start}) async {
    final reading = await _call(
      'appTraffic',
      (api) => api.appTraffic(start.millisecondsSinceEpoch),
    );
    return (
      networkTypes: reading.networkTypes.toSet(),
      rows: [
        for (final row in reading.rows)
          (uid: row.uid, received: row.received, sent: row.sent),
      ],
    );
  }

  @override
  Future<bool> setExternalControl({
    required bool enabled,
    required String secret,
  }) => _call(
    'setExternalControl',
    (api) => api.setExternalControl(enabled, secret),
  );

  @override
  Future<bool> setAutoConnect({required bool enabled}) =>
      _call('setAutoConnect', (api) => api.setAutoConnect(enabled));

  @override
  Future<List<String>?> setSubscriptionReminders(
    List<SubscriptionReminder> reminders,
  ) => _call(
    'setSubscriptionReminders',
    (api) => api.setSubscriptionReminders([
      for (final reminder in reminders)
        SubscriptionReminderMessage(
          key: reminder.key,
          groupId: reminder.groupId,
          name: reminder.name,
          expireMillis: reminder.expire.millisecondsSinceEpoch,
          atMillis: reminder.at.millisecondsSinceEpoch,
          ended: reminder.ended,
        ),
    ]),
  );

  @override
  Future<int?> widgetTransparency() =>
      _call('widgetTransparency', (api) => api.widgetTransparency());

  @override
  Future<bool?> setWidgetTransparency(int percent) => _call(
    'setWidgetTransparency',
    (api) => api.setWidgetTransparency(percent),
  );

  @override
  Future<bool> widgetPlaced() =>
      _call('widgetPlaced', (api) => api.widgetPlaced());

  @override
  Future<({String? languageCode})?> appLanguage() async {
    final kept = await _call('appLanguage', (api) => api.appLanguage());
    if (kept == null) return null;
    return (languageCode: kept.languageCode);
  }

  @override
  Future<bool> setAppLanguage(String? languageCode) async {
    await _call('setAppLanguage', (api) => api.setAppLanguage(languageCode));
    return true;
  }

  @override
  Future<List<ProcessExit>> processExits({required DateTime since}) async => [
    for (final exit in await _call(
      'processExits',
      (api) => api.processExits(since.millisecondsSinceEpoch),
    ))
      ProcessExit(
        process: exit.process,
        crashed: switch (exit.reason) {
          _reasonCrash ||
          _reasonCrashNative ||
          _reasonAnr ||
          _reasonInitializationFailure => true,
          _ => false,
        },
        at: DateTime.fromMillisecondsSinceEpoch(exit.timestampMillis),
      ),
  ];
}

/// `ApplicationExitInfo` reasons for a process that ended by its own fault.
const int _reasonCrash = 4;
const int _reasonCrashNative = 5;
const int _reasonAnr = 6;
const int _reasonInitializationFailure = 7;

/// The keys are the contract with `system_plugin.cpp`. A method the channel
/// lacks throws [MissingPluginException], a failure and not a «no».
final class WindowsSystemChannel extends SystemChannelDefaults {
  WindowsSystemChannel({
    MethodChannel? methods,
    String? ownExecutable,
    ProgramLauncher? launch,
  }) : _methods = methods ?? const MethodChannel(_channelName),
       _ownExecutable = (ownExecutable ?? Platform.resolvedExecutable)
           .toLowerCase(),
       _launch = launch ?? _launchDetached;

  final MethodChannel _methods;
  final String _ownExecutable;
  final ProgramLauncher _launch;

  /// Explorer exits with 1 even when the window opened, so only a start that
  /// failed counts.
  @override
  Future<bool> showApp(String app) =>
      _launchQuietly(_launch, 'explorer.exe', ['/select,', app]);

  /// Without this program: it stays in the tunnel whatever the list says.
  @override
  Future<List<InstalledApp>> installedApps() async {
    final encoded = await _invoke<String>('installedApps');
    if (encoded == null) return const [];
    final decoded = jsonDecode(encoded);
    if (decoded is! List) {
      throw const PlatformFailure(PlatformFailureReason.callFailed);
    }
    return [
      for (final entry in decoded)
        if (entry is Map<String, Object?>)
          if (readString(entry, 'package') case final String packageName)
            if (packageName.toLowerCase() != _ownExecutable)
              InstalledApp(
                packageName: packageName,
                name: readString(entry, 'name'),
                hasIcon: readBool(entry, 'icon') ?? false,
                isLaunchable: readBool(entry, 'launchable') ?? false,
                isSystem: readBool(entry, 'system') ?? false,
              ),
    ];
  }

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) =>
      _invoke<Uint8List>('appIcon', <String, Object?>{
        'package': packageName,
        'size': size,
      });

  @override
  Future<bool> setSecureScreen({required bool enabled}) async =>
      await _invoke<bool>('setSecureScreen', <String, Object?>{
        'enabled': enabled,
      }) ??
      false;

  Future<T?> _invoke<T>(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      return await _methods.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error, stackTrace) {
      _logger.warning('System call $method failed', error, stackTrace);
      throw const PlatformFailure(PlatformFailureReason.callFailed);
    } on MissingPluginException catch (error, stackTrace) {
      _logger.warning('System channel is missing', error, stackTrace);
      throw const PlatformFailure(PlatformFailureReason.channelMissing);
    }
  }

  @override
  Future<bool> userCheckSupported() async {
    try {
      return await _invoke<bool>('userCheckSupported') ?? false;
    } on PlatformFailure {
      return false;
    }
  }

  @override
  Future<UserCheck> checkUser(String reason) async =>
      switch (await _invoke<String>('checkUser', {'reason': reason})) {
        'confirmed' => UserCheck.confirmed,
        'unavailable' => UserCheck.unavailable,
        _ => UserCheck.refused,
      };

  /// Answers false rather than failing: a widget test on Windows has no
  /// plugin, and a provider in error would retry every 200 ms.
  @override
  Future<bool> secureScreenSupported() async {
    try {
      return await _invoke<bool>('secureScreenSupported') ?? false;
    } on PlatformFailure {
      return false;
    }
  }
}

/// No channel: the menu and its icons are files the app reads itself.
final class LinuxSystemChannel extends SystemChannelDefaults {
  LinuxSystemChannel({
    XdgDirectories? directories,
    String? ownExecutable,
    String? localeName,
    ProgramLauncher? launch,
  }) : _directories = directories ?? XdgDirectories.of(Platform.environment),
       _ownExecutable = ownExecutable ?? Platform.resolvedExecutable,
       _locales = _localesOf(localeName ?? Platform.localeName),
       _launch = launch ?? _launchDetached;

  final XdgDirectories _directories;
  final String _ownExecutable;
  final List<String> _locales;
  final ProgramLauncher _launch;

  /// The folder rather than the file: `xdg-open` would run a program.
  @override
  Future<bool> showApp(String app) =>
      _launchQuietly(_launch, 'xdg-open', [File(app).parent.path]);

  /// Read once: icons are looked up by the program the list named.
  late final Future<Map<String, LinuxApplication>> _applications = () async {
    final directories = _directories;
    final locales = _locales;
    final own = _ownExecutable;
    final found = await Isolate.run(
      () => readApplications(directories, locales: locales, exclude: own),
    );
    return {for (final app in found) app.executable: app};
  }();

  @override
  Future<List<InstalledApp>> installedApps() async => [
    for (final app in (await _applications).values)
      InstalledApp(
        packageName: app.executable,
        name: app.name,
        hasIcon: app.icon != null,
        isLaunchable: true,
        isSystem: app.hidden,
      ),
  ];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async {
    final icon = (await _applications)[packageName]?.icon;
    if (icon == null) return null;
    final directories = _directories;
    final path = await Isolate.run(() => findIcon(icon, size, directories));
    return path == null ? null : File(path).readAsBytes();
  }

  /// `ru_RU.UTF-8` tries `ru_RU`, then `ru`, as the Desktop Entry
  /// specification matches `Name[...]`.
  static List<String> _localesOf(String localeName) {
    final language = localeName.split('.').first.split('@').first;
    final short = language.split('_').first;
    return {if (language.contains('_')) language, short}.toList();
  }
}

/// Throws so the screen says the list is unavailable rather than empty.
final class UnsupportedSystemChannel extends SystemChannelDefaults {
  const UnsupportedSystemChannel();

  @override
  Future<List<InstalledApp>> installedApps() async =>
      throw const PlatformFailure(PlatformFailureReason.channelMissing);

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;
}
