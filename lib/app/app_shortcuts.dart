import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/platform/platform_providers.dart';
import '../domain/settings/app_hotkey.dart';
import '../features/home/connect_readiness.dart';
import '../features/settings/hotkey_providers.dart';
import '../features/settings/privacy_providers.dart';
import '../features/settings/settings_search_request.dart';
import '../l10n/app_localizations.dart';
import '../shared/toast/toast_queue.dart';
import '../features/home/pause_control.dart';
import 'desktop/desktop_providers.dart';
import 'desktop/desktop_shell.dart';
import 'desktop/window_title_bar.dart';
import 'router.dart';

class _ToggleTunnelIntent extends Intent {
  const _ToggleTunnelIntent();
}

class _OpenSettingsIntent extends Intent {
  const _OpenSettingsIntent();
}

class _SearchSettingsIntent extends Intent {
  const _SearchSettingsIntent();
}

class _QuitIntent extends Intent {
  const _QuitIntent();
}

class _PrivacyIntent extends Intent {
  const _PrivacyIntent();
}

class _ZoomIntent extends Intent {
  const _ZoomIntent({this.up});

  /// Null returns to 100 %.
  final bool? up;
}

/// Resolved from the focused node upwards, so a focused field or button keeps
/// the space bar. Also owns the global hotkey, since it acts on the press.
class AppShortcuts extends ConsumerStatefulWidget {
  const AppShortcuts({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<AppShortcuts> createState() => _AppShortcutsState();
}

class _AppShortcutsState extends ConsumerState<AppShortcuts> {
  StreamSubscription<void>? _globalPresses;

  @override
  void initState() {
    super.initState();
    final channel = ref.read(globalHotkeyChannelProvider);
    if (!channel.supported) return;
    _globalPresses = channel.pressed.listen((_) => _toggleTunnel());
    unawaited(ref.read(globalHotkeyControllerProvider.notifier).apply());
  }

  @override
  void dispose() {
    unawaited(_globalPresses?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hotkeys = ref.watch(hotkeysControllerProvider);

    return Shortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        for (final entry in hotkeys.entries)
          if (entry.value case final Hotkey hotkey)
            if (!entry.key.desktopOnly || isDesktopShellSupported)
              _activatorOf(hotkey): _intentOf(entry.key),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _ToggleTunnelIntent: CallbackAction<_ToggleTunnelIntent>(
            onInvoke: (_) {
              _toggleTunnel();
              return null;
            },
          ),
          _OpenSettingsIntent: CallbackAction<_OpenSettingsIntent>(
            onInvoke: (_) {
              _openSettings();
              return null;
            },
          ),
          _SearchSettingsIntent: CallbackAction<_SearchSettingsIntent>(
            onInvoke: (_) {
              ref.read(settingsSearchRequestProvider.notifier).ask();
              _openSettings();
              return null;
            },
          ),
          _PrivacyIntent: CallbackAction<_PrivacyIntent>(
            onInvoke: (_) {
              final privacy = ref.read(privacyControllerProvider.notifier);
              unawaited(privacy.toggle());
              final l10n = AppLocalizations.of(context);
              ref
                  .read(toastQueueProvider.notifier)
                  .info(
                    ref.read(privacyControllerProvider).enabled
                        ? l10n.privacyOn
                        : l10n.privacyOff,
                  );
              return null;
            },
          ),
          _ZoomIntent: CallbackAction<_ZoomIntent>(
            onInvoke: (intent) {
              unawaited(_zoom(context, up: intent.up));
              return null;
            },
          ),
          _QuitIntent: CallbackAction<_QuitIntent>(
            onInvoke: (_) {
              // Quits regardless of «close to tray», the shell still confirms.
              if (isDesktopShellSupported) {
                unawaited(closeWindow(ref, quit: true));
              }
              return null;
            },
          ),
        },
        child: widget.child,
      ),
    );
  }

  void _openSettings() {
    final router = ref.read(routerProvider);
    if (router.state.uri.path != AppRoutes.settings) {
      router.push(AppRoutes.settings);
    }
  }

  Future<void> _zoom(BuildContext context, {required bool? up}) async {
    final l10n = AppLocalizations.of(context);
    final scale = ref.read(interfaceScaleControllerProvider.notifier);
    if (up == null) {
      await scale.select(InterfaceScaleController.standard);
    } else {
      await scale.step(up: up);
    }
    ref
        .read(toastQueueProvider.notifier)
        .info(
          l10n.interfaceScaleNow(
            l10n.appearanceInterfaceScaleValue(
              ref.read(interfaceScaleControllerProvider),
            ),
          ),
        );
  }

  void _toggleTunnel() {
    if (ref.read(connectBlockProvider) != null) return;
    unawaited(pressConnect(ref, AppLocalizations.of(context)));
  }

  /// Here rather than on [Hotkey], to keep the domain off the widgets layer.
  SingleActivator _activatorOf(Hotkey hotkey) => SingleActivator(
    hotkey.key,
    control: hotkey.control,
    shift: hotkey.shift,
    alt: hotkey.alt,
    meta: hotkey.meta,
  );

  Intent _intentOf(HotkeyAction action) => switch (action) {
    HotkeyAction.toggleTunnel => const _ToggleTunnelIntent(),
    HotkeyAction.openSettings => const _OpenSettingsIntent(),
    HotkeyAction.searchSettings => const _SearchSettingsIntent(),
    HotkeyAction.privacy => const _PrivacyIntent(),
    HotkeyAction.quit => const _QuitIntent(),
    HotkeyAction.zoomIn => const _ZoomIntent(up: true),
    HotkeyAction.zoomOut => const _ZoomIntent(up: false),
    HotkeyAction.zoomReset => const _ZoomIntent(),
  };
}
