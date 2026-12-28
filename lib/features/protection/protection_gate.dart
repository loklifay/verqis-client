import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/connection/connection_state.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/session_duration.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/brand_mark.dart';
import '../home/connect_button.dart';
import '../home/connection_providers.dart';
import '../servers/servers_providers.dart';
import '../home/connection_fallback_providers.dart';
import 'protection_providers.dart';

/// Covers the whole app until the person is recognised, on opening and after
/// [protectionGrace] out of sight. The app below stays mounted, so a task the
/// person was in the middle of is where they left it.
class AppLock extends ConsumerStatefulWidget {
  const AppLock({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<AppLock> createState() => _AppLockState();
}

class _AppLockState extends ConsumerState<AppLock> {
  late final AppLifecycleListener _lifecycle;
  late bool _locked = ref.read(protectionControllerProvider).app;
  DateTime? _hiddenAt;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _onHide, onShow: _onShow);
    if (_locked) _askAfterFrame();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _onHide() => _hiddenAt ??= DateTime.now();

  void _onShow() {
    final hiddenAt = _hiddenAt;
    _hiddenAt = null;
    if (hiddenAt == null || !ref.read(protectionControllerProvider).app) return;
    if (!_locked) {
      final away = DateTime.now().difference(hiddenAt);
      if (!away.isNegative && away < protectionGrace) return;
      ref.read(userCheckControllerProvider.notifier).forget();
      setState(() => _locked = true);
    }
    _askAfterFrame();
  }

  void _askAfterFrame() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) unawaited(_ask());
  });

  Future<void> _ask() async {
    if (!_locked) return;
    final passed = await ref
        .read(userCheckControllerProvider.notifier)
        .confirm(AppLocalizations.of(context).protectionReason);
    if (passed && mounted) setState(() => _locked = false);
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      ExcludeFocus(
        excluding: _locked,
        child: ExcludeSemantics(
          excluding: _locked,
          child: IgnorePointer(ignoring: _locked, child: widget.child),
        ),
      ),
      if (_locked)
        Material(
          color: context.colors.background,
          child: SafeArea(
            child: _LockScreen(onUnlock: () => unawaited(_ask())),
          ),
        ),
    ],
  );
}

/// Holds back a screen that shows secrets. Once let in, the screen stays open
/// until it is left.
class SecretGate extends ConsumerStatefulWidget {
  const SecretGate({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<SecretGate> createState() => _SecretGateState();
}

class _SecretGateState extends ConsumerState<SecretGate> {
  late bool _open =
      !ref.read(protectionControllerProvider).secrets ||
      ref.read(userCheckControllerProvider.notifier).isFresh();

  @override
  void initState() {
    super.initState();
    if (_open) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_ask());
    });
  }

  Future<void> _ask() async {
    final passed = await ref
        .read(userCheckControllerProvider.notifier)
        .confirm(AppLocalizations.of(context).protectionReason);
    if (passed && mounted) setState(() => _open = true);
  }

  @override
  Widget build(BuildContext context) =>
      _open ? widget.child : _Closed(onUnlock: () => unawaited(_ask()));
}

/// Says which app is closed and whether the session is up, naming no server.
class _LockScreen extends StatelessWidget {
  const _LockScreen({required this.onUnlock});

  final VoidCallback onUnlock;

  static const double _maxWidth = 420;
  static const double _markSize = 72;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: _maxWidth,
                minHeight: constraints.maxHeight,
              ),
              child: Padding(
                padding: EdgeInsets.all(spacing.xl),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Balances the foot, so the mark stands in the middle.
                    const SizedBox.shrink(),
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: spacing.xl),
                      child: Column(
                        children: [
                          const BrandMark(size: _markSize),
                          SizedBox(height: spacing.lg),
                          Text(
                            l10n.appTitle,
                            style: typography.title.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                          SizedBox(height: spacing.xs),
                          Text(
                            l10n.protectionLocked,
                            style: typography.body.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _SessionCard(),
                        SizedBox(height: spacing.lg),
                        AppButton(
                          label: l10n.protectionUnlock,
                          icon: AppIcons.lockScreen,
                          expand: true,
                          autofocus: true,
                          onPressed: onUnlock,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionCard extends ConsumerWidget {
  const _SessionCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final up =
        ref.watch(displayedConnectionStatusProvider) ==
        ConnectionStatus.connected;
    final label = liveStateLabel(ref, l10n);
    final carries = up && label == l10n.homeStateConnected;
    return AppStage(
      title: ref.watch(localSessionActiveProvider)
          ? l10n.screenDpiBypass
          : l10n.protectionVpn,
      status: carries
          ? '$label · ${formatSessionDuration(ref.watch(connectionDurationControllerProvider))}'
          : label,
      tone: switch ((up, carries)) {
        (_, true) => AppStatusTone.good,
        (true, _) => AppStatusTone.warning,
        _ => AppStatusTone.neutral,
      },
    );
  }
}

class _Closed extends StatelessWidget {
  const _Closed({required this.onUnlock});

  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: AppEmptyState(
        icon: AppIcons.lockScreen,
        title: l10n.protectionLocked,
        message: l10n.protectionReason,
        actionLabel: l10n.protectionUnlock,
        onAction: onUnlock,
      ),
    );
  }
}
