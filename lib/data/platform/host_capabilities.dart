/// Plain functions, not providers: the console binary has no container.
library;

import 'dart:io';

/// On macOS the tunnel itself has no channel yet.
bool get onDesktopHost =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

/// The desktop service holds a raise until a network comes, on Android the
/// tunnel's own service does.
bool get waitForNetworkSupported => onDesktopHost || Platform.isAndroid;

/// The Android engine answers a flow that came from the tunnel back into it,
/// whatever the split rules say, desktop routes follow the rules.
bool get repliesKeepToTheTunnel => Platform.isAndroid;

/// The Windows runner reads the choice before any Dart runs, Linux has only
/// Impeller.
bool get hasRendererChoice => Platform.isWindows;

/// A privileged service holds the tunnel and is reached over a local socket.
bool get hasDesktopService => Platform.isWindows || Platform.isLinux;

/// The desktop service turns DNS answers into routes, Android classifies flows.
bool get nameRoutingSupported => hasDesktopService || Platform.isAndroid;

/// Network rules run in the service rather than needing the app awake.
bool get networkRulesInService => hasDesktopService;

/// Something listens on the local port: the desktop service, or an Android
/// foreground service that needs no VPN consent.
bool get proxyModeSupported => hasDesktopService || Platform.isAndroid;

/// The service runs as another account, so the tables reach it over its socket
/// rather than by path.
bool get geoTablesInService => hasDesktopService;

/// A driver on Windows, a cgroup the service marks on Linux, `VpnService` on
/// Android.
bool get appSplitSupported =>
    Platform.isWindows || Platform.isLinux || Platform.isAndroid;

/// The split by program is a driver the person installs and removes, on Linux
/// it is the kernel's, and there is nothing to install.
bool get appSplitHasDriver => Platform.isWindows;

/// A kernel trace in the Windows service, BPF in the Linux one,
/// `NetworkStatsManager` on Android.
bool get appTrafficSupported => hasDesktopService || Platform.isAndroid;

/// zapret2 beside the desktop service, winws2 or nfqws2, or the Android router.
bool get dpiBypassSupported => hasDesktopService || Platform.isAndroid;

/// winws2 brings a driver an antivirus may take away, nfqws2 reads a queue of
/// the kernel's own.
bool get dpiEngineHasDriver => Platform.isWindows;

/// The installer, the manifest and the `.desktop` file register `verqis://`.
bool get linkCommandsSupported =>
    Platform.isAndroid || Platform.isWindows || Platform.isLinux;

/// The launcher pins a shortcut that starts the app as itself.
bool get commandShortcutsSupported => Platform.isAndroid;
