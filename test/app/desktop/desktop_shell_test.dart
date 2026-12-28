import 'dart:async';
import 'dart:io';

import 'package:go_router/go_router.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/desktop/desktop_providers.dart';
import 'package:verqis_client/app/desktop/desktop_shell.dart';
import 'package:verqis_client/app/desktop/tray_clicks.dart';
import 'package:verqis_client/app/desktop/tray_panel.dart';
import 'package:verqis_client/app/desktop/window_geometry.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/version.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/desktop_tray.dart';
import 'package:verqis_client/data/desktop/desktop_window.dart';
import 'package:verqis_client/data/desktop/executable_version.dart';
import 'package:verqis_client/data/desktop/renderer_loss.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';
import 'package:verqis_client/data/desktop/single_instance.dart';
import 'package:verqis_client/data/desktop/windows_autostart.dart';
import 'package:verqis_client/data/platform/global_hotkey_channel.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/data/update/update_download.dart';
import 'package:verqis_client/data/update/update_installer.dart';
import 'package:verqis_client/data/update/update_source.dart';
import 'package:verqis_client/domain/connection/connection_fallback.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/settings/app_hotkey.dart';
import 'package:verqis_client/domain/update/release_version.dart';
import 'package:verqis_client/domain/update/update_release.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/settings/update_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import 'fake_desktop.dart';

/// How many times the application under the shell was built from scratch.
int _mounts = 0;

final ReleaseVersion _running = ReleaseVersion.parse(appRelease)!;
final ReleaseVersion _next = ReleaseVersion(
  _running.year,
  _running.month,
  _running.day + 1,
  1,
);

final class _Source implements UpdateSource {
  @override
  Future<Result<UpdateRelease?>> latest() async => Result.success(
    UpdateRelease(
      version: _next,
      signed: DateTime.utc(2026, 11, 7),
      assets: {
        'test': UpdateAsset(
          name: 'VerqisSetup.exe',
          url: Uri.parse('https://example.org/VerqisSetup.exe'),
          sha256: 'a' * 64,
          size: 1,
        ),
      },
      manifest: '{}',
      signature: '',
    ),
  );
}

ExecutableStamp _stamp(String version) =>
    (written: DateTime.utc(2026, 12, 20), version: version);

/// The system's side: a combination one copy holds is refused to another.
final class _Hotkeys implements GlobalHotkeyChannel {
  Hotkey? held;
  final List<Hotkey?> asked = [];

  @override
  bool get supported => true;

  @override
  Future<bool> register(Hotkey? hotkey) async {
    asked.add(hotkey);
    held = hotkey;
    return true;
  }

  @override
  Stream<void> get pressed => const Stream<void>.empty();
}

final class _RefusingPreferences extends InMemorySharedPreferencesAsync {
  _RefusingPreferences() : super.empty();

  bool refusing = false;

  Never _refuse() => throw PlatformException(code: 'disk-full');

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async => refusing ? _refuse() : super.setString(key, value, options);

  @override
  Future<bool> setBool(
    String key,
    bool value,
    SharedPreferencesOptions options,
  ) async => refusing ? _refuse() : super.setBool(key, value, options);
}

/// A completer is made per call: one made in `setUp` would not wake the test.
final class _Installer implements UpdateInstaller {
  Completer<Result<void>>? _handed;

  void handOver() => _handed?.complete(const Result.success(null));

  @override
  bool offers(UpdateRelease release) => true;

  @override
  Stream<void> get learned => const Stream<void>.empty();

  @override
  Future<Result<void>> install(
    UpdateRelease release, {
    required UpdateProgress onProgress,
  }) => (_handed = Completer<Result<void>>()).future;

  @override
  Future<void> arrived() async {}
}

void main() {
  late FakeTunnelChannel channel;
  late ServiceClient client;
  late FakeDesktopWindow window;
  late FakeDesktopTray tray;
  late Duration now;
  late _RefusingPreferences disk;
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;
  late _Installer installer;
  late List<int> exits;
  late int rendererRestarts;
  late StreamController<ServiceStatus> statuses;
  late SingleInstanceLock lock;
  late ExecutableStamp file;

  setUp(() async {
    _mounts = 0;
    now = Duration.zero;
    channel = FakeTunnelChannel();
    client = ServiceClient(FakeService().connect);
    window = FakeDesktopWindow();
    tray = FakeDesktopTray();
    installer = _Installer();
    exits = <int>[];
    rendererRestarts = 0;
    file = _stamp('26.12.2001.0');
    statuses = StreamController<ServiceStatus>.broadcast();
    // Not the application's own: a copy running on this machine holds that.
    lock = SingleInstanceLock(name: 'verqis-client-test-shell-$pid.lock')
      ..claim();
    disk = _RefusingPreferences();
    SharedPreferencesAsyncPlatform.instance = disk;
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tunnelChannelProvider.overrideWithValue(channel),
        secureStoreProvider.overrideWith((ref) async => InMemorySecureStore()),
        settingsProfilesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        listChecksStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        trafficPolicyStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        serviceClientProvider.overrideWithValue(client),
        desktopServiceStatusProvider.overrideWith((ref) => statuses.stream),
        ownExecutableProvider.overrideWithValue(() async => file),
        desktopWindowProvider.overrideWithValue(window),
        desktopTrayProvider.overrideWithValue(tray),
        startedAfterRendererRestartsProvider.overrideWith(
          (ref) => rendererRestarts,
        ),
        trayClicksProvider.overrideWithValue(
          TrayClicks(echoTime: tray.echoTime, clock: () => now),
        ),
        updateSourceProvider.overrideWithValue(_Source()),
        updateInstallerProvider.overrideWithValue(installer),
        routerProvider.overrideWith(
          (ref) => GoRouter(
            routes: [GoRoute(path: '/', builder: (_, _) => const _Probe())],
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    lock.release();
    if (lock.file.existsSync()) lock.file.deleteSync();
    container.dispose();
    await channel.dispose();
    await client.dispose();
    await window.dispose();
    await tray.dispose();
    await statuses.close();
  });

  Future<void> pumpShell(
    WidgetTester tester, {
    Widget child = const _Probe(),
    DetachedStart? start,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DesktopShell(
            exitProcess: exits.add,
            start: start ?? (_, _) async {},
            lock: lock,
            child: child,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openPanel(WidgetTester tester) async {
    tray.rightClick();
    await settle(tester);
    expect(find.byType(TrayPanel), findsOneWidget);
  }

  Future<void> dismissPanel(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(TrayPanel), findsNothing);
  }

  testWidgets('the tray says what the tunnel is doing', (tester) async {
    await pumpShell(tester);

    expect(tray.connected, isFalse);
    expect(tray.tooltip, contains('Disconnected'));
  });

  testWidgets('the tray says the tunnel waits for a network', (tester) async {
    await pumpShell(tester);

    channel.emitStatus(ConnectionStatus.connecting);
    await settle(tester);
    expect(tray.tooltip, contains('Connecting'));

    channel.emitStatus(
      ConnectionStatus.connecting,
      stage: ConnectingStage.waitingForNetwork,
    );
    await settle(tester);
    expect(tray.tooltip, contains('Waiting for network'));
  });

  testWidgets('the tray counts down to the next try with the window away', (
    tester,
  ) async {
    await pumpShell(tester);

    channel.emitStatus(
      ConnectionStatus.disconnected,
      retryLeft: const Duration(seconds: 45),
      retryWait: const Duration(minutes: 1),
    );
    await settle(tester);
    expect(tray.tooltip, contains('Reconnecting in 00:4'));

    channel.emitStatus(ConnectionStatus.disconnected, stopAsked: true);
    await settle(tester);
    expect(tray.tooltip, contains('Disconnected'));
  });

  testWidgets('the tray counts a pause down and ends it at the service', (
    tester,
  ) async {
    await pumpShell(tester);

    channel.emitStatus(
      ConnectionStatus.disconnected,
      pauseLeft: const Duration(minutes: 15),
    );
    await settle(tester);
    expect(tray.tooltip, contains('Paused · 14:5'));
    expect(tray.menu?.toggle, 'Return now');

    tray.press(TrayPress.toggle);
    await settle(tester);
    expect(channel.pauseResumes, 1);
    expect(channel.startedWith, isEmpty);

    channel.emitStatus(ConnectionStatus.connecting);
    await settle(tester);
    expect(tray.menu?.toggle, 'Cancel');
    channel.emitStatus(ConnectionStatus.disconnected, stopAsked: true);
    await settle(tester);
    expect(tray.tooltip, contains('Disconnected'));
  });

  testWidgets('the tray offers to cancel a chain between two ways in', (
    tester,
  ) async {
    await pumpShell(tester);
    final chain = container.read(connectionFallbackControllerProvider.notifier);

    for (final phase in [FallbackPhase.picking, FallbackPhase.waiting]) {
      chain.state = FallbackState(phase: phase);
      await settle(tester);
      expect(tray.tooltip, contains('Connecting'));
      expect(tray.menu?.toggle, 'Cancel');

      tray.press(TrayPress.toggle);
      await settle(tester);

      expect(tray.menu?.toggle, 'Connect');
      expect(channel.startedWith, isEmpty);
    }
  });

  testWidgets(
    'the application stays mounted while the panel wears the window',
    (tester) async {
      await pumpShell(tester);

      await openPanel(tester);
      expect(find.text('application'), findsNothing);
      expect(find.text('application', skipOffstage: false), findsOneWidget);

      await dismissPanel(tester);
      expect(find.text('application'), findsOneWidget);
      expect(_mounts, 1);
    },
  );

  testWidgets(
    'the panel stands in the work area under the pointer, at its scale',
    (tester) async {
      await pumpShell(tester);

      await openPanel(tester);

      final frame = window.reveals.last.frame ?? Rect.zero;
      final allowed = window.screen.workArea.deflate(8 * 1.5);
      expect(frame.width, TrayPanel.size.width * 1.5);
      expect(allowed.contains(frame.topLeft), isTrue);
      expect(allowed.contains(frame.bottomRight - const Offset(1, 1)), isTrue);
      expect(window.wearsPanel, isTrue);
    },
  );

  testWidgets('the click that dismissed the panel does not open it again', (
    tester,
  ) async {
    await pumpShell(tester);
    await openPanel(tester);
    final reveals = window.reveals.length;

    now += const Duration(seconds: 2);
    window.emit(WindowEvent.blurred);
    await settle(tester);
    now += const Duration(milliseconds: 100);
    tray.rightClick();
    await settle(tester);

    expect(find.byType(TrayPanel), findsNothing);
    expect(window.reveals.length, reveals + 1, reason: 'only the window');
  });

  testWidgets('a click on the icon opens the window, not the panel', (
    tester,
  ) async {
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(100, 100, 1100, 720),
      state: WindowState.normal,
      visible: false,
    );
    await pumpShell(tester);

    tray.click();
    await settle(tester);

    expect(find.byType(TrayPanel), findsNothing);
    expect(window.wearsPanel, isFalse);
    expect(window.current.visible, isTrue);
    expect(window.reveals.last.state, WindowState.normal);
    expect(window.reveals.last.activate, isTrue);
  });

  testWidgets('a click while the panel is up trades it for the window', (
    tester,
  ) async {
    await pumpShell(tester);
    await openPanel(tester);

    tray.click();
    await settle(tester);

    expect(find.byType(TrayPanel), findsNothing);
    expect(window.wearsPanel, isFalse);
    expect(window.current.visible, isTrue);
  });

  testWidgets('a window never moved comes back where it stood', (tester) async {
    await pumpShell(tester);

    await openPanel(tester);
    await dismissPanel(tester);

    expect(window.reveals.last.frame, const Rect.fromLTWH(100, 100, 1100, 720));
    expect(window.reveals.last.state, WindowState.normal);
  });

  testWidgets('a window maximized right after a move comes back where it '
      'was moved', (tester) async {
    const moved = Rect.fromLTWH(300, 200, 900, 600);
    await pumpShell(tester);

    window.current = const WindowPlacement(
      frame: moved,
      state: WindowState.normal,
      visible: true,
    );
    window.emit(WindowEvent.moved);
    await tester.pump(const Duration(milliseconds: 100));
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(0, 0, 1920, 1040),
      state: WindowState.maximized,
      visible: true,
      restoreFrame: moved,
    );
    window.emit(WindowEvent.maximized);
    await settle(tester);

    final geometry = container.read(windowGeometryProvider);
    expect(geometry.read(), moved);
    expect(geometry.readMaximized(), isTrue);
  });

  testWidgets('a window moved and maximized right before a quit comes back '
      'where it was moved', (tester) async {
    const moved = Rect.fromLTWH(300, 200, 900, 600);
    await pumpShell(tester);

    window.current = const WindowPlacement(
      frame: moved,
      state: WindowState.normal,
      visible: true,
    );
    window.emit(WindowEvent.moved);
    await tester.pump(const Duration(milliseconds: 100));
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(0, 0, 1920, 1040),
      state: WindowState.maximized,
      visible: true,
      restoreFrame: moved,
    );
    window.emit(WindowEvent.maximized);
    tray.press(TrayPress.quit);
    await settle(tester);

    expect(exits, <int>[0]);
    final geometry = container.read(windowGeometryProvider);
    expect(geometry.read(), moved);
    expect(geometry.readMaximized(), isTrue);
  });

  testWidgets('a larger scale grows a window below its new minimum', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(100, 100, 500, 500),
      state: WindowState.normal,
      visible: true,
    );
    await pumpShell(tester);

    await container.read(interfaceScaleControllerProvider.notifier).select(200);
    await settle(tester);

    expect(window.current.frame, const Rect.fromLTWH(100, 100, 800, 840));
  });

  testWidgets('a larger scale leaves a maximized window as it is', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    const frame = Rect.fromLTWH(0, 0, 500, 500);
    window.current = const WindowPlacement(
      frame: frame,
      state: WindowState.maximized,
      visible: true,
    );
    await pumpShell(tester);

    await container.read(interfaceScaleControllerProvider.notifier).select(200);
    await settle(tester);

    expect(window.current.frame, frame);
  });

  testWidgets('a maximized window goes back maximized once the panel closes', (
    tester,
  ) async {
    await preferences.setBool(windowMaximizedKey, true);
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(0, 0, 1920, 1040),
      state: WindowState.maximized,
      visible: true,
    );
    await pumpShell(tester);

    await openPanel(tester);
    await dismissPanel(tester);

    expect(window.reveals.last.state, WindowState.maximized);
  });

  testWidgets(
    'a minimized window goes back to the taskbar, not to the screen',
    (tester) async {
      window.current = const WindowPlacement(
        frame: Rect.fromLTWH(100, 100, 1100, 720),
        state: WindowState.minimized,
        visible: true,
      );
      await pumpShell(tester);

      await openPanel(tester);
      await dismissPanel(tester);

      expect(window.reveals.last.state, WindowState.minimized);
      expect(window.reveals.last.activate, isFalse);
    },
  );

  testWidgets('a window that was in the tray stays there after the panel', (
    tester,
  ) async {
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(100, 100, 1100, 720),
      state: WindowState.normal,
      visible: false,
    );
    await pumpShell(tester);

    await openPanel(tester);
    await dismissPanel(tester);

    expect(window.reveals, hasLength(1), reason: 'only the panel');
    expect(window.current.visible, isFalse);
  });

  testWidgets('a later start of the application brings the window forward', (
    tester,
  ) async {
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(100, 100, 1100, 720),
      state: WindowState.normal,
      visible: false,
    );
    await pumpShell(tester);

    window.launch(link: 'vpn://AAAA');
    await settle(tester);

    expect(window.current.visible, isTrue);
    expect(window.reveals.last.activate, isTrue);
  });

  testWidgets('a release handed to the installer ends the application', (
    tester,
  ) async {
    await pumpShell(tester, child: const _StartsUpdate());
    await container.read(updateControllerProvider.notifier).check();
    await tester.tap(find.text(_StartsUpdate.label));
    await tester.pump();

    await pumpShell(tester);
    expect(find.text(_StartsUpdate.label), findsNothing);
    installer.handOver();
    await settle(tester);

    expect(tray.removed, isTrue);
    expect(window.asked, contains('destroy'));
    expect(exits, <int>[0]);
  });

  testWidgets('a start into the tray whose icon is refused for good shows '
      'the window', (tester) async {
    tray.shows = false;
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(100, 100, 1100, 720),
      state: WindowState.normal,
      visible: false,
    );
    await pumpShell(tester);
    await settle(tester);
    expect(window.reveals, isEmpty);

    await tester.pump(const Duration(seconds: 31));
    await settle(tester);

    expect(window.current.visible, isTrue);
    expect(window.reveals, hasLength(1));
  });

  testWidgets('a start into the tray whose icon comes on a second ask stays '
      'in the tray', (tester) async {
    tray.shows = false;
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(100, 100, 1100, 720),
      state: WindowState.normal,
      visible: false,
    );
    await pumpShell(tester);
    await settle(tester);

    tray.shows = true;
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    await tester.pump(const Duration(seconds: 60));
    await settle(tester);

    expect(tray.connected, isNotNull);
    expect(window.reveals, isEmpty);
  });

  testWidgets('a hidden window whose icon the shell later loses for good '
      'comes back', (tester) async {
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(100, 100, 1100, 720),
      state: WindowState.normal,
      visible: false,
    );
    await pumpShell(tester);
    await settle(tester);

    tray.available(false);
    await settle(tester);
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);

    expect(window.current.visible, isTrue);
    expect(window.reveals, hasLength(1));
  });

  testWidgets('a window whose icon is lost while it closes comes back', (
    tester,
  ) async {
    await pumpShell(tester);
    await settle(tester);
    final writing = Completer<void>();
    window
      ..placementHeld = writing.future
      ..emit(WindowEvent.closing);
    await settle(tester);

    tray.available(false);
    await settle(tester);
    writing.complete();
    await settle(tester);
    expect(window.current.visible, isFalse);

    await tester.pump(const Duration(seconds: 31));
    await settle(tester);

    expect(window.current.visible, isTrue);
    expect(window.reveals, hasLength(1));
  });

  testWidgets('a window in the tray whose icon is lost under the panel comes '
      'back once the panel closes', (tester) async {
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(100, 100, 1100, 720),
      state: WindowState.normal,
      visible: false,
    );
    await pumpShell(tester);
    await openPanel(tester);

    tray.available(false);
    await settle(tester);
    await dismissPanel(tester);
    expect(window.current.visible, isFalse);

    await tester.pump(const Duration(seconds: 31));
    await settle(tester);

    expect(window.current.visible, isTrue);
    expect(window.wearsPanel, isFalse);
  });

  testWidgets('a hidden window whose icon the shell adds back stays in the '
      'tray', (tester) async {
    window.current = const WindowPlacement(
      frame: Rect.fromLTWH(100, 100, 1100, 720),
      state: WindowState.normal,
      visible: false,
    );
    await pumpShell(tester);
    await settle(tester);

    tray.available(false);
    await settle(tester);
    tray.available(true);
    await settle(tester);
    await tester.pump(const Duration(seconds: 60));
    await settle(tester);

    expect(window.reveals, isEmpty);
  });

  group('a confirmed quit', () {
    Future<void> up(WidgetTester tester) async {
      container.listen(connectionStateControllerProvider, (_, _) {});
      statuses.add(ServiceStatus.ready);
      channel.emitStatus(ConnectionStatus.connected);
      await settle(tester);
    }

    Future<void> quit(WidgetTester tester) async {
      tray.press(TrayPress.quit);
      await settle(tester);
    }

    testWidgets('a stop refused leaves the window open, and the next quit '
        'stops again', (tester) async {
      await pumpShell(tester);
      await up(tester);
      channel.stopFailure = const PlatformFailure(
        PlatformFailureReason.callFailed,
      );

      await quit(tester);

      expect(exits, isEmpty);
      expect(window.current.visible, isTrue);

      channel.stopFailure = null;
      await quit(tester);
      expect(channel.stopCalls, 2);
      expect(exits, isEmpty, reason: 'down only once the tunnel says so');

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle(tester);

      expect(exits, <int>[0]);
    });

    Future<void> refusedStop(WidgetTester tester) async {
      channel.stopFailure = const TunnelFailure(
        TunnelFailureReason.serviceUnavailable,
      );
      await container
          .read(connectionFallbackControllerProvider.notifier)
          .toggle();
      await settle(tester);
      expect(
        container.read(connectionStateControllerProvider),
        ConnectionStatus.failed,
      );
      channel.stopFailure = null;
    }

    testWidgets('after a disconnect by hand was refused stops again', (
      tester,
    ) async {
      await pumpShell(tester);
      await up(tester);
      await refusedStop(tester);

      await quit(tester);
      expect(channel.stopCalls, 2);
      expect(exits, isEmpty, reason: 'down only once the tunnel says so');

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle(tester);

      expect(exits, <int>[0]);
    });

    testWidgets('after a refused disconnect the service carried out all the '
        'same goes at once', (tester) async {
      await pumpShell(tester);
      await up(tester);
      await refusedStop(tester);
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle(tester);

      await quit(tester);

      expect(channel.stopCalls, 1);
      expect(exits, <int>[0]);
    });

    testWidgets('a stop refused by a service that is gone does not hold the '
        'window', (tester) async {
      await pumpShell(tester);
      await up(tester);
      channel.stopFailure = const PlatformFailure(
        PlatformFailureReason.callFailed,
      );
      await quit(tester);
      expect(exits, isEmpty);

      statuses.add(ServiceStatus.unavailable);
      await settle(tester);
      await quit(tester);

      expect(exits, <int>[0]);
    });

    testWidgets('over an unapplied draft of a profile asks first', (
      tester,
    ) async {
      await container
          .read(profilesEnabledControllerProvider.notifier)
          .set(enabled: true);
      final created = await container
          .read(settingsProfilesControllerProvider.notifier)
          .create('Work');
      final id = (created as Success<SettingsProfile>).value.id;
      final drafts = container.read(profileDraftsProvider.notifier)..begin(id);
      await drafts.revise(
        id,
        (profile) => Result.success(
          profile.copyWith(network: const SessionNetwork(mtu: 1360)),
        ),
      );
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await pumpShell(
        tester,
        child: Router.withConfig(config: container.read(routerProvider)),
      );
      await settle(tester);

      await quit(tester);
      expect(find.text(l10n.profileDraftLeaveTitle), findsOneWidget);
      await tester.tap(find.text(l10n.commonCancel));
      await settle(tester);
      expect(exits, isEmpty);

      await quit(tester);
      await tester.tap(find.text(l10n.commonClose));
      await settle(tester);
      expect(exits, <int>[0]);
    });

    testWidgets('during a stop already under way waits for its end', (
      tester,
    ) async {
      await pumpShell(tester);
      await up(tester);
      channel.emitStatus(ConnectionStatus.disconnecting);
      await settle(tester);

      await quit(tester);
      expect(exits, isEmpty);

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle(tester);

      expect(exits, <int>[0]);
    });
  });

  group('a restart in place', () {
    const hotkey = Hotkey(LogicalKeyboardKey.keyV, control: true, alt: true);

    test('lets the global hotkey go before the new copy starts', () async {
      final hotkeys = _Hotkeys()..held = hotkey;
      Hotkey? heldAtStart;

      final started = await restartDesktop(
        window,
        tray,
        hotkey: (channel: hotkeys, hotkey: hotkey),
        lock: lock,
        start: (_, _) async => heldAtStart = hotkeys.held,
        exitProcess: exits.add,
      );

      expect(started, isTrue);
      expect(heldAtStart, isNull);
      expect(hotkeys.asked, <Hotkey?>[null]);
      expect(exits, <int>[0]);
    });

    test(
      'takes the global hotkey back when the new copy does not start',
      () async {
        final hotkeys = _Hotkeys()..held = hotkey;

        final started = await restartDesktop(
          window,
          tray,
          hotkey: (channel: hotkeys, hotkey: hotkey),
          lock: lock,
          start: (_, _) async => throw const ProcessException('verqis', []),
          exitProcess: exits.add,
        );

        expect(started, isFalse);
        expect(hotkeys.held, hotkey);
        expect(window.holdsLock, isTrue);
        expect(exits, isEmpty);
      },
    );

    test('that did not start leaves to a copy that took the lock '
        'meanwhile', () async {
      final other = SingleInstanceLock(name: lock.name);
      addTearDown(other.release);
      final hotkeys = _Hotkeys()..held = hotkey;

      final started = await restartDesktop(
        window,
        tray,
        hotkey: (channel: hotkeys, hotkey: hotkey),
        lock: lock,
        start: (_, _) async {
          expect(other.claim(), isA<InstanceLockHeld>());
          throw const ProcessException('verqis', []);
        },
        exitProcess: exits.add,
      );

      expect(started, isTrue);
      expect(window.holdsLock, isFalse);
      expect(hotkeys.held, isNull);
      expect(exits, <int>[0]);
    }, skip: !Platform.isWindows);
  });

  testWidgets('a restart a screen asked for that did not start puts the tray '
      'icon back', (tester) async {
    await pumpShell(
      tester,
      start: (_, _) async => throw const ProcessException('verqis', []),
    );

    container.read(restartRequestControllerProvider.notifier).request();
    await settle(tester);

    expect(tray.removed, isFalse);
    expect(exits, isEmpty);
    window.emit(WindowEvent.closing);
    await settle(tester);
    expect(window.current.visible, isFalse);
  });

  testWidgets('a restart asked for again while one starts the new copy '
      'starts one', (tester) async {
    final starting = Completer<void>();
    var starts = 0;
    await pumpShell(
      tester,
      start: (_, _) {
        starts++;
        return starting.future;
      },
    );

    container.read(restartRequestControllerProvider.notifier).request();
    await settle(tester);
    container.read(restartRequestControllerProvider.notifier).request();
    await settle(tester);
    starting.complete();
    await settle(tester);

    expect(starts, 1);
    expect(exits, <int>[0]);
  });

  testWidgets('a restart asked for again while one fails to start leaves the '
      'lock and the tray icon with this copy', (tester) async {
    final starting = Completer<void>();
    var starts = 0;
    await pumpShell(
      tester,
      start: (_, _) {
        starts++;
        return starting.future;
      },
    );

    container.read(restartRequestControllerProvider.notifier).request();
    await settle(tester);
    container.read(restartRequestControllerProvider.notifier).request();
    await settle(tester);
    starting.completeError(const ProcessException('verqis', []));
    await settle(tester);

    expect(starts, 1);
    expect(window.holdsLock, isTrue);
    expect(tray.removed, isFalse);
    expect(exits, isEmpty);
  });

  testWidgets('a restart whose window placement was not kept goes on', (
    tester,
  ) async {
    await pumpShell(tester);
    disk.refusing = true;

    container.read(restartRequestControllerProvider.notifier).request();
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(exits, <int>[0]);
  });

  testWidgets('a quit whose window placement was not kept goes on', (
    tester,
  ) async {
    await pumpShell(tester);
    disk.refusing = true;

    tray.press(TrayPress.quit);
    await settle(tester);

    expect(exits, <int>[0]);
  });

  group('a service that is back', () {
    for (final status in [
      ServiceStatus.ready,
      ServiceStatus.newer,
      // A rolled back install puts the older service under a newer window.
      ServiceStatus.outdated,
    ]) {
      testWidgets('${status.name} over a replaced file starts the new copy', (
        tester,
      ) async {
        var starts = 0;
        await pumpShell(tester, start: (_, _) async => starts++);

        statuses.add(ServiceStatus.unavailable);
        await settle(tester);
        file = _stamp('26.12.2701.0');
        statuses.add(status);
        await settle(tester);

        expect(starts, 1);
        expect(exits, <int>[0]);
      });

      testWidgets('${status.name} over the same file leaves the window', (
        tester,
      ) async {
        var starts = 0;
        await pumpShell(tester, start: (_, _) async => starts++);

        statuses.add(ServiceStatus.unavailable);
        await settle(tester);
        statuses.add(status);
        await settle(tester);

        expect(starts, 0);
        expect(exits, isEmpty);
      });
    }

    testWidgets('starts the new copy over a file built before this window '
        'started and without a version', (tester) async {
      var starts = 0;
      file = (written: DateTime.utc(2026, 12, 20), version: null);
      await pumpShell(tester, start: (_, _) async => starts++);

      file = (written: DateTime.utc(2026, 12, 21), version: null);
      statuses.add(ServiceStatus.ready);
      await settle(tester);

      expect(starts, 1);
    });
  });

  testWidgets('an installer about to replace the files has the window leave '
      'over a live tunnel without a question', (tester) async {
    container.listen(connectionStateControllerProvider, (_, _) {});
    await pumpShell(tester);
    statuses.add(ServiceStatus.ready);
    channel.emitStatus(ConnectionStatus.connected);
    await settle(tester);

    window.emit(WindowEvent.installerWaits);
    await settle(tester);

    expect(exits, <int>[0]);
    expect(tray.removed, isTrue);
    channel.emitStatus(ConnectionStatus.disconnected);
    await settle(tester);
  });

  group('a lost graphics device', () {
    testWidgets('starts a new copy that knows how many came before it', (
      tester,
    ) async {
      final started = <List<String>>[];
      await pumpShell(
        tester,
        start: (_, arguments) async => started.add(arguments),
      );

      window.emit(WindowEvent.rendererLost);
      await settle(tester);

      expect(started, [
        ['$rendererRestartsArgument=1'],
      ]);
      expect(exits, <int>[0]);
    });

    testWidgets('brings a window put away in the tray back there', (
      tester,
    ) async {
      final started = <List<String>>[];
      await pumpShell(
        tester,
        start: (_, arguments) async => started.add(arguments),
      );
      window.emit(WindowEvent.closing);
      await settle(tester);

      window.emit(WindowEvent.rendererLost);
      await settle(tester);

      expect(started.single, contains(trayArgument));
    });

    testWidgets('lost again right after the restarts leaves the window', (
      tester,
    ) async {
      var starts = 0;
      rendererRestarts = rendererRestartLimit;
      await pumpShell(tester, start: (_, _) async => starts++);

      window.emit(WindowEvent.rendererLost);
      await settle(tester);

      expect(starts, 0);
      expect(exits, isEmpty);
      expect(tray.removed, isFalse);
    });
  });

  testWidgets('the tray menu takes the tunnel down', (tester) async {
    await pumpShell(tester);
    channel.emitStatus(ConnectionStatus.connected);
    await settle(tester);

    tray.press(TrayPress.toggle);
    await settle(tester);

    expect(channel.stopCalls, 1);
    channel.emitStatus(ConnectionStatus.disconnected);
    await settle(tester);
  });

  testWidgets('closing the window sends it to the tray', (tester) async {
    await pumpShell(tester);

    window.emit(WindowEvent.closing);
    await settle(tester);

    expect(window.current.visible, isFalse);
  });
}

class _StartsUpdate extends ConsumerWidget {
  const _StartsUpdate();

  static const String label = 'install';

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
    child: TextButton(
      onPressed: () =>
          unawaited(ref.read(updateControllerProvider.notifier).install()),
      child: const Text(label),
    ),
  );
}

class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    _mounts++;
  }

  @override
  Widget build(BuildContext context) => const Text('application');
}
