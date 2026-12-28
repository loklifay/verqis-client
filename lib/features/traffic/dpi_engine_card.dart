import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/traffic/dpi_engine.dart';
import '../../data/traffic/dpi_engine_plan.dart';
import '../../domain/connection/connection_state.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/settings_providers.dart';
import 'dpi_engine_providers.dart';

/// The zapret2 component the desktop bypass runs: a block asking for it while
/// it is missing or held back, a quiet group with its version once installed.
class DpiEngineCard extends ConsumerStatefulWidget {
  const DpiEngineCard({super.key});

  @override
  ConsumerState<DpiEngineCard> createState() => _DpiEngineCardState();
}

class _DpiEngineCardState extends ConsumerState<DpiEngineCard> {
  @override
  void initState() {
    super.initState();
    // The question may have come while the card was away.
    WidgetsBinding.instance.addPostFrameCallback((_) => _askExposed());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(dpiEngineControllerProvider).value;
    final work = ref.watch(dpiEngineWorkControllerProvider);
    ref.listen(dpiEngineWorkControllerProvider, (_, next) {
      if (next is! DpiEngineExposed) return;
      WidgetsBinding.instance.addPostFrameCallback((_) => _askExposed());
    });

    if (work case DpiEngineWorking(:final task)) {
      return AppProgress(
        label: switch (task) {
          DpiEngineTask.install => l10n.dpiEngineInstalling,
          DpiEngineTask.remove => l10n.dpiEngineRemoving,
        },
      );
    }
    if (status == null) return const AppProgress();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (work case DpiEngineRefused(:final task, :final failure)
            when !task.isDoneBy(status.component)) ...[
          AppBanner(
            kind: AppMessageKind.error,
            message: failure.localized(l10n),
          ),
          SizedBox(height: context.spacing.md),
        ],
        switch (status.component) {
          DpiComponent.unknown => AppBanner(
            kind: AppMessageKind.warning,
            title: l10n.dpiEngineTitle,
            message: l10n.dpiEngineUnknown,
          ),
          DpiComponent.unsupported => AppHint(
            title: dpiEngineHasDriver
                ? l10n.dpiEngineUnsupported
                : l10n.dpiEngineUnsupportedLinux,
          ),
          DpiComponent.absent => AppBanner(
            kind: AppMessageKind.warning,
            title: l10n.dpiEngineTitle,
            message: l10n.dpiEngineAbsent,
            action: AppButton(
              label: l10n.dpiEngineInstall,
              onPressed: () => unawaited(_install(status.version)),
            ),
          ),
          DpiComponent.blocked => AppBanner(
            kind: AppMessageKind.warning,
            title: l10n.dpiEngineTitle,
            message: dpiEngineHasDriver
                ? l10n.dpiEngineBlocked
                : l10n.dpiEngineBlockedLinux,
            action: Wrap(
              spacing: context.spacing.sm,
              children: [
                AppButton(
                  label: l10n.commonRetry,
                  onPressed: () => unawaited(_install(status.version)),
                ),
                AppButton(
                  label: l10n.commonDelete,
                  variant: AppButtonVariant.text,
                  icon: AppIcons.delete,
                  onPressed: () => unawaited(_remove()),
                ),
              ],
            ),
          ),
          DpiComponent.installed => _Installed(
            version: status.version,
            onRemove: () => unawaited(_remove()),
          ),
        },
      ],
    );
  }

  Future<void> _install(String version) async {
    final l10n = AppLocalizations.of(context);
    final agreed = await showAppConfirm(
      context: context,
      title: l10n.dpiEngineInstallTitle,
      message: dpiEngineHasDriver
          ? l10n.dpiEngineInstallMessage(version)
          : l10n.dpiEngineInstallMessageLinux(version),
      icon: AppIcons.install,
      confirmLabel: l10n.dpiEngineInstall,
    );
    if (!agreed || !mounted) return;
    await ref
        .read(dpiEngineWorkControllerProvider.notifier)
        .begin(DpiEngineTask.install);
  }

  Future<void> _remove() async {
    final l10n = AppLocalizations.of(context);
    final agreed = await showAppConfirm(
      context: context,
      title: l10n.dpiEngineRemoveTitle,
      message: dpiEngineHasDriver
          ? l10n.dpiEngineRemoveMessage
          : l10n.dpiEngineRemoveMessageLinux,
      icon: AppIcons.delete,
      confirmLabel: l10n.commonDelete,
      danger: true,
    );
    if (!agreed || !mounted) return;
    await ref
        .read(dpiEngineWorkControllerProvider.notifier)
        .begin(DpiEngineTask.remove);
  }

  /// The helper sits where this account may write, so the prompt would raise
  /// whatever file is there. The answer goes on even if the card is left.
  Future<void> _askExposed() async {
    if (!mounted) return;
    final work = ref.read(dpiEngineWorkControllerProvider.notifier);
    final task = work.takeExposed();
    if (task == null) return;
    final l10n = AppLocalizations.of(context);
    final anyway = await showAppConfirm(
      context: context,
      title: l10n.serviceInstallExposedTitle,
      message: l10n.serviceInstallExposedMessage,
      icon: AppIcons.security,
      confirmLabel: switch (task) {
        DpiEngineTask.install => l10n.dpiEngineInstall,
        DpiEngineTask.remove => l10n.commonDelete,
      },
      danger: true,
    );
    if (anyway) await work.begin(task, acceptExposure: true);
  }
}

/// What winws2 does for the live session, and the way to remove it.
class _Installed extends ConsumerWidget {
  const _Installed({required this.version, required this.onRemove});

  final String version;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(dpiEngineStateControllerProvider);
    return AppSection(
      label: l10n.dpiEngineTitle,
      footnote: switch (state) {
        // Flows are not held back during a restart, so no site is left unreachable.
        DpiEngineState.starting ||
        DpiEngineState.failed => AppHint(title: l10n.dpiEngineGap),
        DpiEngineState.blocked => AppBanner(
          kind: AppMessageKind.warning,
          message: dpiEngineHasDriver
              ? l10n.failureDpiEngineBlocked
              : l10n.failureDpiEngineBlockedLinux,
        ),
        DpiEngineState.running ||
        DpiEngineState.off ||
        DpiEngineState.absent ||
        DpiEngineState.unsupported => null,
      },
      child: AppCard(
        padding: EdgeInsets.zero,
        child: AppListTile(
          title: l10n.dpiEngineInstalled(version),
          subtitle: switch (state) {
            DpiEngineState.running => l10n.dpiEngineRunning,
            DpiEngineState.starting => l10n.dpiEngineStarting,
            DpiEngineState.failed => l10n.dpiEngineFailed,
            DpiEngineState.blocked ||
            DpiEngineState.off ||
            DpiEngineState.absent ||
            DpiEngineState.unsupported => null,
          },
          trailing: AppButton(
            label: l10n.commonDelete,
            variant: AppButtonVariant.text,
            icon: AppIcons.delete,
            onPressed: onRemove,
          ),
        ),
      ),
    );
  }
}

/// winws2's own arguments for the names written by hand, stored only when the
/// service takes every one of them.
class DpiEngineArgumentsField extends ConsumerStatefulWidget {
  const DpiEngineArgumentsField({super.key});

  @override
  ConsumerState<DpiEngineArgumentsField> createState() =>
      _DpiEngineArgumentsFieldState();
}

class _DpiEngineArgumentsFieldState
    extends ConsumerState<DpiEngineArgumentsField> {
  late final TextEditingController _arguments = TextEditingController(
    text: ref.read(dpiEngineArgumentsControllerProvider).join(' '),
  );
  String? _error;

  @override
  void dispose() {
    _arguments.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppTextField(
          header: dpiEngineHasDriver
              ? l10n.dpiEngineArguments
              : l10n.dpiEngineArgumentsLinux,
          helper: l10n.dpiEngineArgumentsHelper,
          hint: '--payload=tls_client_hello --lua-desync=fakedsplit:pos=midsld',
          controller: _arguments,
          errorText: _error,
          monospace: true,
          maxLines: 4,
          onChanged: (_) => setState(() => _error = null),
        ),
        SizedBox(height: context.spacing.md),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(
            onPressed: () => _apply(l10n),
            child: Text(l10n.commonApply),
          ),
        ),
      ],
    );
  }

  void _apply(AppLocalizations l10n) {
    final arguments = splitDpiEngineArguments(_arguments.text);
    for (final argument in arguments) {
      if (dpiEngineArgumentProblem(argument) != null) {
        setState(() => _error = l10n.dpiEngineArgumentRefused(argument));
        return;
      }
    }
    if (!dpiEngineArgumentsFit(arguments)) {
      setState(() => _error = l10n.dpiEngineArgumentRefused(arguments.last));
      return;
    }
    unawaited(
      ref.read(dpiEngineArgumentsControllerProvider.notifier).set(arguments),
    );
  }
}

/// Ports captured for the names written by hand beside the standard ones,
/// stored only when the service takes both lists.
class DpiEnginePortsField extends ConsumerStatefulWidget {
  const DpiEnginePortsField({super.key});

  @override
  ConsumerState<DpiEnginePortsField> createState() =>
      _DpiEnginePortsFieldState();
}

class _DpiEnginePortsFieldState extends ConsumerState<DpiEnginePortsField> {
  late final DpiEnginePorts _stored = ref.read(
    dpiEnginePortsControllerProvider,
  );
  late final TextEditingController _tcp = TextEditingController(
    text: _stored.tcp.join(', '),
  );
  late final TextEditingController _udp = TextEditingController(
    text: _stored.udp.join(', '),
  );
  String? _tcpError;
  String? _udpError;

  @override
  void dispose() {
    _tcp.dispose();
    _udp.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppTextField(
          header: l10n.dpiEnginePortsTcp,
          hint: '8443, 9000-9010',
          controller: _tcp,
          errorText: _tcpError,
          monospace: true,
          onChanged: (_) => setState(() => _tcpError = null),
        ),
        SizedBox(height: context.spacing.md),
        AppTextField(
          header: l10n.dpiEnginePortsUdp,
          helper: l10n.dpiEnginePortsHelper,
          hint: '8443',
          controller: _udp,
          errorText: _udpError,
          monospace: true,
          onChanged: (_) => setState(() => _udpError = null),
        ),
        SizedBox(height: context.spacing.md),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(
            onPressed: () => _apply(l10n),
            child: Text(l10n.commonApply),
          ),
        ),
      ],
    );
  }

  void _apply(AppLocalizations l10n) {
    final tcp = splitDpiEnginePorts(_tcp.text);
    final udp = splitDpiEnginePorts(_udp.text);
    final tcpError = _problem(tcp, l10n);
    final udpError = _problem(udp, l10n);
    if (tcpError != null || udpError != null) {
      setState(() {
        _tcpError = tcpError;
        _udpError = udpError;
      });
      return;
    }
    unawaited(
      ref.read(dpiEnginePortsControllerProvider.notifier).set((
        tcp: tcp,
        udp: udp,
      )),
    );
  }

  String? _problem(List<String> entries, AppLocalizations l10n) {
    for (final entry in entries) {
      if (!dpiEnginePortsFit([entry])) return l10n.dpiEnginePortsRefused(entry);
    }
    return dpiEnginePortsFit(entries) ? null : l10n.dpiEnginePortsTooMany;
  }
}
