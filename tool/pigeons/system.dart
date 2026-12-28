import 'package:pigeon/pigeon.dart';

class DeviceTraitsMessage {
  DeviceTraitsMessage({
    required this.television,
    required this.camera,
    required this.opensDocuments,
    required this.createsDocuments,
    required this.ikev2,
  });

  bool television;
  bool camera;

  /// A real `ACTION_OPEN_DOCUMENT` handler, not a television's stub.
  bool opensDocuments;

  /// A real `ACTION_CREATE_DOCUMENT` handler. Without one a file goes to Downloads.
  bool createsDocuments;

  /// Android 13 and up with IPsec tunnels, where the system raises IKEv2.
  bool ikev2;
}

/// The app's own choice over the system's dark theme.
enum NightModeMessage { followSystem, light, dark }

/// Unavailable is a device with no screen lock to ask with.
enum UserCheckMessage { confirmed, refused, unavailable }

enum Ikev2CheckMessage { ok, wrongPassword, notRsa, unreadable, caUnreadable }

class InstalledAppMessage {
  InstalledAppMessage({
    required this.packageName,
    required this.name,
    required this.hasIcon,
    required this.launchable,
    required this.system,
    required this.uid,
    required this.firstInstalled,
  });

  String packageName;

  /// Null when the label is the package name.
  String? name;

  bool hasIcon;
  bool launchable;
  bool system;
  int? uid;

  /// Milliseconds since the epoch, as `PackageInfo.firstInstallTime` counts.
  int? firstInstalled;
}

/// The network under any tunnel, in the spelling of a trusted network.
class ObservedNetworkMessage {
  ObservedNetworkMessage({
    required this.transport,
    required this.subnet,
    required this.gateway,
    required this.name,
    required this.metered,
  });

  String transport;
  String? subnet;
  String? gateway;
  String? name;

  /// As the system counts the cost, whatever the transport.
  bool metered;
}

enum LocalNetworkAnswerMessage { granted, refused, blocked }

enum NetworkNamesAnswerMessage {
  granted,
  refused,
  nearbyDevicesBlocked,
  locationBlocked,
}

/// [reason] is `ApplicationExitInfo`'s, read in Dart.
class ProcessExitMessage {
  ProcessExitMessage({
    required this.process,
    required this.reason,
    required this.timestampMillis,
  });

  String process;
  int reason;
  int timestampMillis;
}

/// A null [languageCode] is the device language.
class AppLanguageMessage {
  AppLanguageMessage({required this.languageCode});

  String? languageCode;
}

class TunnelLeakMessage {
  TunnelLeakMessage({required this.exitAddress});

  /// Null when the far end was not reached.
  String? exitAddress;
}

class AppTrafficMessage {
  AppTrafficMessage({
    required this.uid,
    required this.received,
    required this.sent,
  });

  int uid;
  int received;
  int sent;
}

class AppTrafficReadingMessage {
  AppTrafficReadingMessage({required this.networkTypes, required this.rows});

  /// The `ConnectivityManager` types that answered and were summed.
  List<int> networkTypes;
  List<AppTrafficMessage> rows;
}

/// One reminder of a subscription's end, worded by Android at [atMillis].
class SubscriptionReminderMessage {
  SubscriptionReminderMessage({
    required this.key,
    required this.groupId,
    required this.name,
    required this.expireMillis,
    required this.atMillis,
    required this.ended,
  });

  /// Shown once: a reminder whose key was shown is not shown again.
  String key;
  String groupId;
  String name;
  int expireMillis;
  int atMillis;
  bool ended;
}

/// Android alone: the desktop's few calls stay on a channel of their own.
@HostApi()
abstract class SystemHostApi {
  @async
  DeviceTraitsMessage deviceTraits();

  @async
  List<InstalledAppMessage> installedApps();

  /// The store each of [packages] came from, a call to the package manager
  /// apiece. One the system names no store for is absent.
  @async
  Map<String, String> installersOf(List<String> packages);

  /// The packages that open any `http` or `https` link.
  @async
  List<String> browserPackages();

  /// PNG bytes, [size] pixels a side.
  @async
  Uint8List appIcon(String packageName, int size);

  bool openVpnSettings();

  ObservedNetworkMessage? currentNetwork();

  bool networkNamesSupported();

  bool networkNamesGranted();

  @async
  NetworkNamesAnswerMessage requestNetworkNames();

  /// True wherever the system does not ask: before Android 17, or targeting below it.
  bool localNetworkGranted();

  @async
  LocalNetworkAnswerMessage requestLocalNetwork();

  /// The name the file got in Downloads, null when Android 9 or older was
  /// refused the storage permission.
  @async
  String? saveToDownloads(String fileName, Uint8List bytes);

  bool openAppSettings();

  /// The system page of another app, false where it could not be opened.
  bool openAppDetails(String packageName);

  bool batteryExempt();

  bool requestBatteryExemption();

  bool mockLocationAllowed();

  /// The developer settings, or the device information with the build number
  /// while those stay hidden.
  bool openDeveloperSettings();

  /// Opens what an IKEv2 access would use, base64, as the system would.
  @async
  Ikev2CheckMessage checkIkev2(
    String? bundle,
    String bundlePassword,
    String? serverCa,
  );

  /// Whether there is a window to apply it to now.
  bool setSecureScreen(bool enabled);

  bool userCheckSupported();

  /// The system's own window with [reason] on it: a fingerprint, a face or
  /// the code of the lock.
  @async
  UserCheckMessage checkUser(String reason);

  /// Whether there is a window to apply it to now.
  bool setBrightScreen(bool enabled);

  /// Whether the settings were written.
  @async
  bool setExternalControl(bool enabled, String secret);

  /// Whether it was written. The boot receiver reads it with no Dart to ask.
  @async
  bool setAutoConnect(bool enabled);

  /// Null when they were not written, otherwise the keys of those due that no
  /// notification may show, left to the window. An alarm shows the rest with no
  /// Dart to ask, an empty list cancels it.
  @async
  List<String>? setSubscriptionReminders(
    List<SubscriptionReminderMessage> reminders,
  );

  /// How see-through a widget placed from now on is, in percent.
  @async
  int widgetTransparency();

  /// Whether it was written. Every widget placed already takes it too.
  @async
  bool setWidgetTransparency(int percent);

  /// Whether a widget stands on a home screen, which may list the servers.
  bool widgetPlaced();

  /// Null where the system keeps no language of its own.
  AppLanguageMessage? appLanguage();

  @async
  void setAppLanguage(String? languageCode);

  @async
  void setLauncherIcon(String alias);

  /// False below Android 12, where the system keeps no mode per app.
  @async
  bool setNightMode(NightModeMessage mode);

  @async
  bool pinIconShortcut(Uint8List icon, String label);

  /// A `verqis://` command [link] on the home screen, [id] updated in place.
  @async
  bool pinCommandShortcut(String id, String link, String label);

  /// An application of the home screen that raises [serverId] first, [id]
  /// updated in place. False when the launcher takes no shortcuts or the
  /// application has no launcher entry.
  @async
  bool pinOpenAppShortcut(
    String id,
    String serverId,
    String packageName,
    String label,
  );

  /// False when a pinned one kept its label.
  @async
  bool renameCommandShortcuts(Map<String, String> labels);

  @async
  List<ProcessExitMessage> processExits(int sinceMillis);

  /// Null where there is no tunnel network to bind to.
  @async
  TunnelLeakMessage? probeTunnelLeak();

  /// «Usage access», which reading other apps' bytes needs.
  bool usageAccessGranted();

  /// False where there is no such page.
  bool openUsageAccessSettings();

  /// Bytes by uid on Wi-Fi and mobile since [startMillis], without this app's.
  @async
  AppTrafficReadingMessage appTraffic(int startMillis);
}

/// Android alone, while Dart listens. [packageChanges]: the package each
/// install, removal or update names, once per change. [powerSaving]: whether
/// the system saves power, told once on listening and again at each change.
@EventChannelApi()
abstract class SystemEventsApi {
  String packageChanges();

  bool powerSaving();
}
