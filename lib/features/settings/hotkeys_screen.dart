import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/platform_providers.dart';
import '../../domain/settings/app_hotkey.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_keycap.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/setting_anchor.dart';
import 'hotkey_providers.dart';

/// The window's combinations work while it has the keyboard, the last group's is taken from the machine.
class HotkeysScreen extends ConsumerWidget {
  const HotkeysScreen({super.key});

  static const List<HotkeyAction> _tunnel = [HotkeyAction.toggleTunnel];
  static const List<HotkeyAction> _window = [
    HotkeyAction.openSettings,
    HotkeyAction.searchSettings,
    HotkeyAction.privacy,
    HotkeyAction.quit,
  ];
  static const List<HotkeyAction> _zoom = [
    HotkeyAction.zoomIn,
    HotkeyAction.zoomOut,
    HotkeyAction.zoomReset,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final hotkeys = ref.watch(hotkeysControllerProvider);
    final global = ref.watch(globalHotkeyControllerProvider);
    final systemWide = ref.watch(globalHotkeyChannelProvider).supported;
    assert(
      {..._tunnel, ..._window, ..._zoom}.length == HotkeyAction.values.length,
      'Every action stands in one group',
    );

    return AppScreen(
      title: l10n.screenHotkeys,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          _Group(
            label: l10n.hotkeysGroupTunnel,
            actions: _tunnel,
            hotkeys: hotkeys,
          ),
          _Group(
            label: l10n.hotkeysGroupWindow,
            actions: _window,
            hotkeys: hotkeys,
          ),
          _Group(
            label: l10n.hotkeysGroupZoom,
            actions: _zoom,
            hotkeys: hotkeys,
            note: AppHint(title: l10n.hotkeysMessage),
          ),
          if (systemWide)
            SettingAnchor(
              link: SettingLink.applicationHotkeysGlobal,
              child: AppSection(
                label: l10n.hotkeysGroupGlobal,
                footnote: AppHint(
                  title: global == null
                      ? l10n.hotkeysGlobalMessage
                      : l10n.hotkeysGlobalWarning,
                ),
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: _GlobalRow(hotkey: global),
                ),
              ),
            ),
          AppButton(
            label: l10n.hotkeysResetAll,
            variant: AppButtonVariant.tonal,
            icon: AppIcons.reconnect,
            onPressed: () => unawaited(_resetAll(context, ref, l10n)),
          ),
        ],
      ),
    );
  }

  Future<void> _resetAll(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final toasts = ref.read(toastQueueProvider.notifier);
    final before = ref.read(hotkeysControllerProvider);
    final systemWide = container.read(globalHotkeyChannelProvider).supported;
    final global = systemWide
        ? container.read(globalHotkeyControllerProvider)
        : null;
    await container.read(hotkeysControllerProvider.notifier).resetAll();
    if (global != null) {
      await container.read(globalHotkeyControllerProvider.notifier).set(null);
    }
    toasts.undoable(
      l10n.hotkeysAllDefaultsBack,
      undoLabel: l10n.commonUndo,
      onUndo: () => unawaited(() async {
        await _putBack(container, before);
        if (global != null) {
          await _putGlobalBack(container, toasts, l10n, global);
        }
      }()),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({
    required this.label,
    required this.actions,
    required this.hotkeys,
    this.note,
  });

  final String label;
  final List<HotkeyAction> actions;
  final Map<HotkeyAction, Hotkey?> hotkeys;
  final Widget? note;

  @override
  Widget build(BuildContext context) => AppSection(
    label: label,
    footnote: note,
    child: AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final action in actions)
            _HotkeyRow(action: action, hotkey: hotkeys[action]),
        ],
      ),
    ),
  );
}

/// Outlives the screen: the toast stays after it is left. Row by row, each
/// taking its combination back from whichever row holds it now.
Future<void> _putBack(
  ProviderContainer container,
  Map<HotkeyAction, Hotkey?> before,
) async {
  final controller = container.read(hotkeysControllerProvider.notifier);
  for (final action in HotkeyAction.values) {
    if (container.read(hotkeysControllerProvider)[action] != before[action]) {
      await controller.set(action, before[action]);
    }
  }
}

/// Asks the system again, which may have given the combination to another
/// application meanwhile.
Future<void> _putGlobalBack(
  ProviderContainer container,
  ToastQueue toasts,
  AppLocalizations l10n,
  Hotkey previous,
) async {
  _sayGlobal(
    toasts,
    l10n,
    previous,
    await container.read(globalHotkeyControllerProvider.notifier).set(previous),
  );
}

void _sayGlobal(
  ToastQueue toasts,
  AppLocalizations l10n,
  Hotkey asked,
  ({bool given, HotkeyAction? holder}) answer,
) {
  if (!answer.given) {
    toasts.error(l10n.hotkeysRefused(asked.label));
  } else if (answer.holder case final holder?) {
    toasts.info(l10n.hotkeysTaken(hotkeyActionLabel(l10n, holder)));
  }
}

/// The context menu is the only way to make an action stop answering the
/// keyboard. Both of its changes go at once and the toast puts them back.
class _HotkeyRow extends ConsumerWidget {
  const _HotkeyRow({required this.action, required this.hotkey});

  final HotkeyAction action;
  final Hotkey? hotkey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return AppMenuAnchor(
      entries: [
        AppMenuItem(
          label: l10n.hotkeysReset,
          icon: AppIcons.reconnect,
          onSelected: () => unawaited(
            _change(context, ref, l10n, l10n.hotkeysDefaultBack, reset: true),
          ),
        ),
        AppMenuItem(
          label: l10n.hotkeysClear,
          icon: AppIcons.close,
          danger: true,
          enabled: hotkey != null,
          onSelected: () => unawaited(
            _change(context, ref, l10n, l10n.hotkeysCleared, reset: false),
          ),
        ),
      ],
      child: AppListTile(
        title: hotkeyActionLabel(l10n, action),
        icon: _hotkeyActionIcon(action),
        trailing: _Combination(hotkey: hotkey),
        onTap: () => unawaited(_record(context, ref, l10n)),
      ),
    );
  }

  Future<void> _record(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final controller = ref.read(hotkeysControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    final recorded = await _showHotkeyRecorder(context: context, global: false);
    if (recorded == null) return;

    final holder = await controller.set(action, recorded);
    if (holder == null) return;
    toasts.info(l10n.hotkeysTaken(hotkeyActionLabel(l10n, holder)));
  }

  /// The newest wins: a default taken back from another row says so in the
  /// toast.
  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    String done, {
    required bool reset,
  }) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final controller = ref.read(hotkeysControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    final before = ref.read(hotkeysControllerProvider);
    final global = ref.read(globalHotkeyControllerProvider);
    final holder = reset
        ? await controller.reset(action)
        : await controller.set(action, null);
    toasts.undoable(
      done,
      description: holder == null
          ? null
          : l10n.hotkeysTaken(hotkeyActionLabel(l10n, holder)),
      undoLabel: l10n.commonUndo,
      onUndo: () => unawaited(() async {
        await _putBack(container, before);
        if (global != null &&
            container.read(globalHotkeyControllerProvider) == null) {
          await _putGlobalBack(container, toasts, l10n, global);
        }
      }()),
    );
  }
}

class _GlobalRow extends ConsumerWidget {
  const _GlobalRow({required this.hotkey});

  final Hotkey? hotkey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return AppMenuAnchor(
      entries: [
        AppMenuItem(
          label: l10n.hotkeysClear,
          icon: AppIcons.close,
          danger: true,
          enabled: hotkey != null,
          onSelected: () => unawaited(_clear(context, ref, l10n)),
        ),
      ],
      child: AppListTile(
        title: hotkeyActionLabel(l10n, globalHotkeyAction),
        icon: AppIcons.connect,
        trailing: _Combination(hotkey: hotkey),
        onTap: () => unawaited(_record(context, ref, l10n)),
      ),
    );
  }

  Future<void> _record(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final controller = ref.read(globalHotkeyControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    final recorded = await _showHotkeyRecorder(context: context, global: true);
    if (recorded == null) return;

    _sayGlobal(toasts, l10n, recorded, await controller.set(recorded));
  }

  Future<void> _clear(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final previous = hotkey;
    if (previous == null) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final toasts = ref.read(toastQueueProvider.notifier);
    await ref.read(globalHotkeyControllerProvider.notifier).set(null);
    toasts.undoable(
      l10n.hotkeysCleared,
      undoLabel: l10n.commonUndo,
      onUndo: () =>
          unawaited(_putGlobalBack(container, toasts, l10n, previous)),
    );
  }
}

class _Combination extends StatelessWidget {
  const _Combination({required this.hotkey});

  final Hotkey? hotkey;

  @override
  Widget build(BuildContext context) {
    final combination = hotkey;

    if (combination == null) {
      return Text(
        AppLocalizations.of(context).hotkeysNone,
        style: context.typography.label.copyWith(
          color: context.colors.textMuted,
        ),
      );
    }

    return AppKeycap(label: combination.label);
  }
}

class _Keycaps extends StatelessWidget {
  const _Keycaps({required this.keys});

  final List<String?> keys;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final plus = context.typography.label.copyWith(
      color: context.colors.textMuted,
    );

    return Wrap(
      spacing: spacing.xs,
      runSpacing: spacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (index, key) in keys.indexed) ...[
          if (index > 0) Text('+', style: plus),
          AppKeycap(label: key),
        ],
      ],
    );
  }
}

/// Null when dismissed. [global] also refuses a combination without a modifier
/// or without a virtual-key code.
Future<Hotkey?> _showHotkeyRecorder({
  required BuildContext context,
  required bool global,
}) => showAppSheet<Hotkey>(
  context: context,
  title: AppLocalizations.of(context).hotkeysRecordTitle,
  builder: (context) => _Recorder(global: global),
);

class _Recorder extends StatefulWidget {
  const _Recorder({required this.global});

  final bool global;

  @override
  State<_Recorder> createState() => _RecorderState();
}

class _RecorderState extends State<_Recorder> {
  HotkeyProblem? _problem;

  /// Left on the caps beside the reason until the next key goes down.
  Hotkey? _refused;

  List<String> _held = const <String>[];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final problem = _problem;

    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.global
                ? l10n.hotkeysRecordGlobalMessage
                : l10n.hotkeysRecordMessage,
            style: context.typography.body.copyWith(
              color: context.colors.textMuted,
            ),
          ),
          SizedBox(height: spacing.lg),
          _Keycaps(keys: _refused?.keycaps ?? [..._held, null]),
          if (problem != null) ...[
            SizedBox(height: spacing.lg),
            AppBanner(
              kind: AppMessageKind.warning,
              message: switch (problem) {
                HotkeyProblem.globalNeedsModifier => l10n.hotkeysNeedsModifier,
                HotkeyProblem.notACombination => l10n.hotkeysNotACombination,
              },
            ),
          ],
        ],
      ),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final held = modifierLabels(
      control: keyboard.isControlPressed,
      shift: keyboard.isShiftPressed,
      alt: keyboard.isAltPressed,
      meta: keyboard.isMetaPressed,
    );
    if (event is! KeyDownEvent) {
      setState(() => _held = held);
      return KeyEventResult.handled;
    }

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (isModifierKey(event.logicalKey)) {
      setState(() {
        _held = held;
        _refused = null;
      });
      return KeyEventResult.handled;
    }

    final recorded = Hotkey(
      event.logicalKey,
      control: keyboard.isControlPressed,
      shift: keyboard.isShiftPressed,
      alt: keyboard.isAltPressed,
      meta: keyboard.isMetaPressed,
    );

    final problem = hotkeyProblem(recorded, global: widget.global);
    if (problem != null) {
      setState(() {
        _problem = problem;
        _refused = recorded;
      });
      return KeyEventResult.handled;
    }
    Navigator.of(context).pop(recorded);
    return KeyEventResult.handled;
  }
}

String hotkeyActionLabel(AppLocalizations l10n, HotkeyAction action) =>
    switch (action) {
      HotkeyAction.toggleTunnel => l10n.hotkeysActionToggle,
      HotkeyAction.openSettings => l10n.hotkeysActionSettings,
      HotkeyAction.searchSettings => l10n.hotkeysActionSearch,
      HotkeyAction.privacy => l10n.hotkeysActionPrivacy,
      HotkeyAction.quit => l10n.hotkeysActionQuit,
      HotkeyAction.zoomIn => l10n.hotkeysActionZoomIn,
      HotkeyAction.zoomOut => l10n.hotkeysActionZoomOut,
      HotkeyAction.zoomReset => l10n.hotkeysActionZoomReset,
    };

IconData _hotkeyActionIcon(HotkeyAction action) => switch (action) {
  HotkeyAction.toggleTunnel => AppIcons.connect,
  HotkeyAction.openSettings => AppIcons.settings,
  HotkeyAction.searchSettings => AppIcons.search,
  HotkeyAction.privacy => AppIcons.privacy,
  HotkeyAction.quit => AppIcons.close,
  HotkeyAction.zoomIn => AppIcons.zoomIn,
  HotkeyAction.zoomOut => AppIcons.zoomOut,
  HotkeyAction.zoomReset => AppIcons.zoomReset,
};
