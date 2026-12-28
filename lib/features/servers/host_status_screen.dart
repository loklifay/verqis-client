import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/text/ansi.dart';
import '../../data/install/console_guard.dart';
import '../../data/install/host_status.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/l10n/limit_text.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/widgets/ansi_text.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/privacy_providers.dart';
import 'host_console_providers.dart';
import 'missing_server_screen.dart';
import 'server_maintenance_actions.dart';
import 'servers_providers.dart';

class HostStatusScreen extends ConsumerStatefulWidget {
  const HostStatusScreen({required this.serverId, super.key});

  final String serverId;

  @override
  ConsumerState<HostStatusScreen> createState() => _HostStatusScreenState();
}

class _HostStatusScreenState extends ConsumerState<HostStatusScreen> {
  final TextEditingController _command = TextEditingController();
  late final FocusNode _commandFocus = FocusNode(onKeyEvent: _onCommandKey);

  /// Typed commands, newest last. Kept off the disk, a command may carry a
  /// password.
  final List<String> _history = <String>[];

  /// Into [_history] while it is being walked, null on the line being typed.
  int? _recalled;
  String _draft = '';
  bool _refreshing = false;

  @override
  void dispose() {
    _commandFocus.dispose();
    _command.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final server = ref
        .watch(serversControllerProvider)
        .value
        ?.servers
        .withId(widget.serverId);
    if (server == null || server.credentials == null) {
      return MissingServerScreen(
        title: l10n.screenHostStatus,
        icon: AppIcons.server,
      );
    }

    final console = ref.watch(hostConsoleControllerProvider(widget.serverId));
    final controller = ref.read(
      hostConsoleControllerProvider(widget.serverId).notifier,
    );

    final prompt = _promptOf(
      server.credentials?.userName ?? '',
      console.value?.status.hostName ?? '',
    );

    return AppScreen(
      title: l10n.screenHostStatus,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _MachineStage(
                console: console,
                refreshing: _refreshing,
                onRefresh: () => unawaited(_refresh()),
              ),
              SizedBox(height: context.spacing.sm),
              AppHint(title: l10n.hostStatusMessage),
            ],
          ),
          ServerMaintenanceSection(server: server),
          if (console.value?.status case final HostStatus status) ...[
            _Containers(
              containers: status.containers,
              onCommand: (command) => unawaited(_run(command, typed: false)),
              onRestart: (command) => unawaited(_restart(command)),
              onRebuild: () => unawaited(
                context.push('${AppRoutes.serverMove}?id=${widget.serverId}'),
              ),
            ),
            _Ports(status: status),
            if (status.interfaces.isNotEmpty)
              _Traffic(interfaces: status.interfaces),
          ],
          _Console(
            serverId: widget.serverId,
            prompt: prompt,
            controller: _command,
            focusNode: _commandFocus,
            lines: console.value?.lines ?? const <ConsoleLine>[],
            running: console.value?.running,
            stopping: console.value?.stopping ?? false,
            onRun: () => unawaited(_run(_command.text, typed: true)),
            onStop: () => unawaited(controller.stop()),
            onClear: controller.clear,
          ),
        ],
      ),
    );
  }

  /// A failed read starts over with a new session. An answered one is read
  /// again over the one it holds.
  Future<void> _refresh() async {
    final provider = hostConsoleControllerProvider(widget.serverId);
    if (ref.read(provider).hasError) {
      ref.invalidate(provider);
      return;
    }
    setState(() => _refreshing = true);
    await ref.read(provider.notifier).refresh();
    if (mounted) setState(() => _refreshing = false);
  }

  /// Enter from a keyboard runs, Shift+Enter breaks the line. A soft keyboard
  /// only breaks it, the button runs.
  KeyEventResult _onCommandKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        !HardwareKeyboard.instance.isShiftPressed) {
      if (event is KeyDownEvent) unawaited(_run(_command.text, typed: true));
      return KeyEventResult.handled;
    }
    final text = _command.text;
    final caret = _command.selection;
    if (!caret.isValid || !caret.isCollapsed) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowUp &&
        !text.substring(0, caret.start).contains('\n')) {
      return _recall(-1);
    }
    if (key == LogicalKeyboardKey.arrowDown &&
        !text.substring(caret.end).contains('\n')) {
      return _recall(1);
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _recall(int step) {
    final current = _recalled;
    if (current == null && (step > 0 || _history.isEmpty)) {
      return KeyEventResult.ignored;
    }
    if (current == null) _draft = _command.text;
    final next = (current ?? _history.length) + step;
    if (next < 0) return KeyEventResult.handled;
    _recalled = next < _history.length ? next : null;
    final shown = next < _history.length ? _history[next] : _draft;
    _command.value = TextEditingValue(
      text: shown,
      selection: TextSelection.collapsed(offset: shown.length),
    );
    return KeyEventResult.handled;
  }

  /// A [typed] line leaves the field only once it is on its way.
  Future<void> _run(String command, {required bool typed}) async {
    if (command.trim().isEmpty) return;
    if (consoleDangerOf(command) case final ConsoleDanger danger) {
      if (!await _confirm(command, danger) || !mounted) return;
    }
    if (typed) {
      final line = command.trim();
      if (_history.isEmpty || _history.last != line) _history.add(line);
      _recalled = null;
      _draft = '';
      _command.clear();
    } else {
      _command.text = command;
    }
    await ref
        .read(hostConsoleControllerProvider(widget.serverId).notifier)
        .run(command);
  }

  /// The card that offered it shows how the container came back.
  Future<void> _restart(String command) async {
    await _run(command, typed: false);
    if (mounted) await _refresh();
  }

  Future<bool> _confirm(String command, ConsoleDanger danger) async {
    final l10n = AppLocalizations.of(context);
    final why = switch (danger) {
      ConsoleDanger.erasesData => l10n.hostStatusConsoleDangerErases,
      ConsoleDanger.cutsAccess => l10n.hostStatusConsoleDangerCutsAccess,
      ConsoleDanger.stopsMachine => l10n.hostStatusConsoleDangerStops,
    };
    final confirmed = await showAppConfirm(
      context: context,
      title: l10n.hostStatusConsoleDangerTitle,
      message: '\$ ${command.trim()}\n\n$why',
      cancelLabel: l10n.commonCancel,
      icon: AppIcons.sshClient,
      confirmLabel: l10n.hostStatusConsoleDangerRun,
      danger: true,
    );
    return confirmed;
  }
}

/// At this share of memory or disk taken, the machine is near its end.
const double _nearlyFull = 0.9;

double? _shareOf(int used, int total) =>
    total <= 0 ? null : (used / total).clamp(0, 1).toDouble();

/// How the machine stands, read once with the screen: the dot says whether it
/// answers and whether anything on it needs a look, the wells what it is.
class _MachineStage extends StatelessWidget {
  const _MachineStage({
    required this.console,
    required this.refreshing,
    required this.onRefresh,
  });

  final AsyncValue<HostConsole> console;
  final bool refreshing;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final busy = refreshing || (!console.hasValue && !console.hasError);
    final refresh = busy
        ? SizedBox.square(
            dimension: kMinInteractiveDimension,
            child: Center(
              child: AppButtonSpinner(color: context.colors.textSecondary),
            ),
          )
        : AppIconButton(
            icon: AppIcons.refresh,
            tooltip: l10n.hostStatusRefresh,
            onPressed: onRefresh,
          );

    return switch (console) {
      // A retrying provider is AsyncLoading carrying the error.
      AsyncValue(hasError: true, :final error) => AppStage(
        title: l10n.hostStatusStageTitle,
        status: error is AppFailure
            ? error.localized(l10n)
            : l10n.hostStatusFailed,
        tone: AppStatusTone.danger,
        trailing: refresh,
      ),
      AsyncData(:final value) => _StatusStage(
        status: value.status,
        trailing: refresh,
      ),
      _ => AppStage(
        title: l10n.hostStatusStageTitle,
        status: l10n.hostStatusStageReading,
        trailing: refresh,
      ),
    };
  }
}

class _StatusStage extends StatelessWidget {
  const _StatusStage({required this.status, required this.trailing});

  final HostStatus status;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final memory = _shareOf(
      status.memoryTotal - status.memoryAvailable,
      status.memoryTotal,
    );
    final disk = _shareOf(status.diskTotal - status.diskFree, status.diskTotal);
    final stopped = status.containers
        .where((container) => !container.running)
        .length;
    final tunnelsDown = status.containers
        .where((container) => container.downInterface != null)
        .length;
    final concerns = [
      if (stopped > 0) l10n.hostStatusStageStopped(stopped),
      if (tunnelsDown > 0) l10n.hostStatusStageTunnelDown(tunnelsDown),
      if ((disk ?? 0) >= _nearlyFull) l10n.hostStatusStageDiskFull,
      if ((memory ?? 0) >= _nearlyFull) l10n.hostStatusStageMemoryFull,
    ];
    final system = [
      status.operatingSystem,
      status.kernel,
    ].where((line) => line.isNotEmpty).join(' · ');

    return AppStage(
      title: l10n.hostStatusStageTitle,
      status: [l10n.hostStatusStageUp, ...concerns].join(' · '),
      tone: concerns.isEmpty ? AppStatusTone.good : AppStatusTone.warning,
      trailing: trailing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppEvenRow(
            children: [
              AppStageWell(
                icon: AppIcons.measure,
                title: status.load.isEmpty ? '—' : _formatLoad(l10n, status),
                detail: l10n.hostStatusLoad,
              ),
              AppStageWell(
                icon: AppIcons.deadline,
                title: _formatUptime(l10n, status.uptime),
                detail: l10n.hostStatusUptime,
              ),
            ],
          ),
          if (memory != null || disk != null) ...[
            SizedBox(height: context.spacing.sm),
            AppEvenRow(
              children: [
                if (memory != null)
                  AppStageWell(
                    icon: AppIcons.quota,
                    title: _formatUsed(
                      l10n,
                      status.memoryTotal - status.memoryAvailable,
                      status.memoryTotal,
                    ),
                    detail: l10n.hostStatusMemory,
                    fill: memory,
                    tone: memory >= _nearlyFull
                        ? AppStatusTone.warning
                        : AppStatusTone.neutral,
                  ),
                if (disk != null)
                  AppStageWell(
                    icon: AppIcons.install,
                    title: _formatUsed(
                      l10n,
                      status.diskTotal - status.diskFree,
                      status.diskTotal,
                    ),
                    detail: l10n.hostStatusDisk,
                    fill: disk,
                    tone: disk >= _nearlyFull
                        ? AppStatusTone.warning
                        : AppStatusTone.neutral,
                  ),
              ],
            ),
          ],
          if (status.hostName.isNotEmpty || system.isNotEmpty) ...[
            SizedBox(height: context.spacing.sm),
            AppStageWell(
              icon: AppIcons.server,
              title: status.hostName.isEmpty ? system : status.hostName,
              titlePrivacy: status.hostName.isEmpty
                  ? null
                  : PrivacyCategory.names,
              detail: status.hostName.isEmpty || system.isEmpty ? null : system,
            ),
          ],
        ],
      ),
    );
  }
}

/// A share of the cores: a bare load average means nothing without them.
String _formatLoad(AppLocalizations l10n, HostStatus status) {
  final processors = status.processors;
  if (processors <= 0) {
    return status.load.map((value) => value.toStringAsFixed(2)).join(' · ');
  }
  return status.load
      .map(
        (value) =>
            l10n.hostStatusLoadPercent((value / processors * 100).round()),
      )
      .join(' · ');
}

String _formatUsed(AppLocalizations l10n, int used, int total) =>
    '${formatVolume(l10n, used < 0 ? 0 : used)} / ${formatVolume(l10n, total)}';

String _formatUptime(AppLocalizations l10n, Duration uptime) {
  final days = uptime.inDays;
  final hours = uptime.inHours % 24;
  final minutes = uptime.inMinutes % 60;
  if (days > 0) {
    return '${l10n.unitDaysShort(days)} ${l10n.unitHoursShort(hours)}';
  }
  if (hours > 0) {
    return '${l10n.unitHoursShort(hours)} ${l10n.unitMinutesShort(minutes)}';
  }
  return l10n.unitMinutesShort(minutes);
}

typedef _Column = ({bool flexible, bool end});

/// Every column but the flexible one is as wide as its widest cell, so the
/// values of all rows line up.
class _Grid extends StatelessWidget {
  const _Grid({required this.columns, required this.rows});

  final List<_Column> columns;
  final List<List<String>> rows;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final label = context.typography.label;
    final heading = label.copyWith(color: context.colors.textSecondary);
    final value = label.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Table(
      columnWidths: {
        for (var index = 0; index < columns.length; index++)
          index: columns[index].flexible
              ? const FlexColumnWidth()
              : const IntrinsicColumnWidth(),
      },
      children: [
        for (final row in rows)
          TableRow(
            children: [
              for (var index = 0; index < columns.length; index++)
                Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: index == 0 ? 0 : spacing.sm,
                    bottom: spacing.xs,
                  ),
                  child: Text(
                    row[index],
                    textAlign: columns[index].end
                        ? TextAlign.end
                        : TextAlign.start,
                    style: index == 0 ? heading : value,
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _Containers extends StatelessWidget {
  const _Containers({
    required this.containers,
    required this.onCommand,
    required this.onRestart,
    required this.onRebuild,
  });

  final List<HostContainer> containers;
  final void Function(String command) onCommand;
  final void Function(String command) onRestart;
  final VoidCallback onRebuild;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.hostStatusContainers,
      child: containers.isEmpty
          ? AppCard(
              child: Text(
                l10n.hostStatusContainersNone,
                style: context.typography.label.copyWith(
                  color: context.colors.textMuted,
                ),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, container) in containers.indexed) ...[
                  if (index > 0) SizedBox(height: context.spacing.sm),
                  _ContainerCard(
                    container: container,
                    onCommand: onCommand,
                    onRestart: onRestart,
                    onRebuild: onRebuild,
                  ),
                ],
              ],
            ),
    );
  }
}

class _ContainerCard extends StatelessWidget {
  const _ContainerCard({
    required this.container,
    required this.onCommand,
    required this.onRestart,
    required this.onRebuild,
  });

  final HostContainer container;
  final void Function(String command) onCommand;
  final void Function(String command) onRestart;
  final VoidCallback onRebuild;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(container.name, style: context.typography.body),
          SizedBox(height: spacing.xs),
          AppStatusLine(
            text: container.status,
            tone: container.healthy
                ? AppStatusTone.good
                : AppStatusTone.warning,
          ),
          if (container.downInterface case final interface?) ...[
            SizedBox(height: spacing.xs),
            Text(
              l10n.hostStatusContainerTunnelDown(interface),
              style: context.typography.label.copyWith(
                color: context.colors.textMuted,
              ),
            ),
          ],
          if (container.image case final image?)
            _Image(image: image, onRebuild: onRebuild),
          if (!container.keepsLog) ...[
            SizedBox(height: spacing.xs),
            Text(
              l10n.hostStatusContainerNoLog,
              style: context.typography.label.copyWith(
                color: context.colors.textMuted,
              ),
            ),
          ],
          SizedBox(height: spacing.sm),
          Wrap(
            spacing: spacing.sm,
            children: [
              if (container.keepsLog)
                AppButton(
                  label: l10n.hostStatusContainerLog,
                  variant: AppButtonVariant.tonal,
                  onPressed: () => onCommand(container.logCommand),
                ),
              AppButton(
                label: l10n.hostStatusContainerRestart,
                icon: AppIcons.restart,
                variant: AppButtonVariant.tonal,
                onPressed: () => onRestart(container.restartCommand),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The base in sentence case, the rest as the image reports it.
String _systemLabel(String system) => system.isEmpty
    ? system
    : '${system[0].toUpperCase()}${system.substring(1)}';

class _Image extends StatelessWidget {
  const _Image({required this.image, required this.onRebuild});

  final ContainerImage image;
  final VoidCallback onRebuild;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final facts = [
      _systemLabel(image.system),
      if (image.builtAt case final built?)
        l10n.hostStatusImageBuilt(
          DateFormat.yMMMd(locale).format(built.toLocal()),
        ),
      if (image.core case final core?) 'Xray $core',
      if (image.awgEngine case final engine?) 'AmneziaWG $engine',
      if (image.awgPatch case final patch?) l10n.hostStatusImagePatch(patch),
      if (image.go case final go?) 'Go $go',
    ];

    final newBase = image.outdated ? image.rebuiltOn : null;

    return Padding(
      padding: EdgeInsets.only(top: context.spacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            facts.join(' · '),
            style: context.typography.label.copyWith(
              color: context.colors.textMuted,
            ),
          ),
          if (newBase case final base?) ...[
            SizedBox(height: context.spacing.sm),
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.hostStatusImageOutdated(_systemLabel(base)),
              action: AppButton(
                label: l10n.serverDetailsMove,
                variant: AppButtonVariant.text,
                onPressed: onRebuild,
              ),
            ),
          ]
          // Quieter than a new branch of the system: a known lag only.
          else if (image.behind) ...[
            SizedBox(height: context.spacing.xs),
            Text(
              l10n.hostStatusImageBehind,
              style: context.typography.label.copyWith(
                color: context.colors.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Ports extends StatelessWidget {
  const _Ports({required this.status});

  final HostStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final muted = context.typography.label.copyWith(
      color: context.colors.textMuted,
    );

    return AppSection(
      label: l10n.hostStatusPorts,
      footnote: _Firewall(firewall: status.firewall),
      child: AppCard(
        child: status.ports.isEmpty
            ? Text(l10n.hostStatusPortsNone, style: muted)
            : _Grid(
                columns: const [
                  (flexible: false, end: false),
                  (flexible: false, end: true),
                  (flexible: true, end: true),
                ],
                rows: [
                  for (final port in status.ports)
                    [
                      port.transport,
                      '${port.port}',
                      [
                        if (port.process.isNotEmpty) port.process,
                        if (!port.public) l10n.hostStatusPortLocal,
                      ].join(' · '),
                    ],
                ],
              ),
      ),
    );
  }
}

class _Firewall extends StatelessWidget {
  const _Firewall({required this.firewall});

  final HostFirewall firewall;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (state, tone) = switch (firewall) {
      HostFirewall.absent => (
        l10n.hostStatusFirewallNone,
        AppStatusTone.neutral,
      ),
      HostFirewall.active => (
        l10n.hostStatusFirewallActive,
        AppStatusTone.good,
      ),
      HostFirewall.inactive => (
        l10n.hostStatusFirewallInactive,
        AppStatusTone.warning,
      ),
      HostFirewall.unreadable => (
        l10n.hostStatusFirewallUnreadable,
        AppStatusTone.neutral,
      ),
    };
    return Padding(
      padding: EdgeInsetsDirectional.only(start: context.spacing.xs),
      child: AppStatusLine(
        text: l10n.hostStatusFirewallState(state),
        tone: tone,
      ),
    );
  }
}

class _Traffic extends StatelessWidget {
  const _Traffic({required this.interfaces});

  final List<HostInterface> interfaces;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.hostStatusNetwork,
      child: AppCard(
        child: _Grid(
          columns: const [
            (flexible: true, end: false),
            (flexible: false, end: false),
            (flexible: false, end: true),
            (flexible: false, end: false),
            (flexible: false, end: true),
          ],
          rows: [
            for (final adapter in interfaces)
              [
                adapter.name,
                '↓',
                formatVolume(l10n, adapter.receivedBytes),
                '↑',
                formatVolume(l10n, adapter.sentBytes),
              ],
          ],
        ),
      ),
    );
  }
}

/// Longer output is folded to this many lines, and a running command shows
/// its last ones.
const int _foldedLines = 20;

/// The field grows to this many lines, then scrolls.
const int _commandLines = 6;

/// A shell's own: `#` says the account is root.
String _promptOf(String user, String host) {
  final who = host.isEmpty ? user : '$user@$host';
  return '$who:~${user == 'root' ? '#' : r'$'}';
}

class _Console extends StatelessWidget {
  const _Console({
    required this.serverId,
    required this.prompt,
    required this.controller,
    required this.focusNode,
    required this.lines,
    required this.running,
    required this.stopping,
    required this.onRun,
    required this.onStop,
    required this.onClear,
  });

  final String serverId;
  final String prompt;
  final TextEditingController controller;
  final FocusNode focusNode;
  final List<ConsoleLine> lines;
  final String? running;
  final bool stopping;
  final VoidCallback onRun;
  final VoidCallback onStop;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final command = running;
    final busy = command != null;

    return AppSection(
      label: l10n.hostStatusConsole,
      action: lines.isEmpty
          ? null
          : AppButton(
              label: l10n.hostStatusConsoleClear,
              icon: AppIcons.delete,
              variant: AppButtonVariant.text,
              onPressed: busy ? null : onClear,
            ),
      footnote: AppHint(
        title: l10n.hostStatusConsoleNoteTitle,
        text: l10n.hostStatusConsoleNote,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceRaised,
              borderRadius: context.radii.mdAll,
            ),
            child: Padding(
              padding: EdgeInsets.all(spacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (lines.isEmpty && !busy)
                    Text(
                      l10n.hostStatusConsoleEmpty,
                      style: context.typography.mono.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  for (final (index, line) in lines.indexed) ...[
                    if (index > 0) SizedBox(height: spacing.md),
                    _Entry(key: ObjectKey(line), prompt: prompt, line: line),
                  ],
                  if (command != null) ...[
                    if (lines.isNotEmpty) SizedBox(height: spacing.md),
                    _RunningEntry(
                      serverId: serverId,
                      prompt: prompt,
                      command: command,
                    ),
                  ],
                ],
              ),
            ),
          ),
          SizedBox(height: spacing.sm),
          AppTextField(
            controller: controller,
            focusNode: focusNode,
            hint: l10n.hostStatusConsoleHint,
            monospace: true,
            enabled: !busy,
            maxLines: _commandLines,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
          ),
          SizedBox(height: spacing.sm),
          if (busy)
            AppButton(
              label: l10n.hostStatusConsoleStop,
              icon: AppIcons.stop,
              variant: AppButtonVariant.tonal,
              loading: stopping,
              onPressed: stopping ? null : onStop,
            )
          else
            AppButton(label: l10n.commonApply, onPressed: onRun),
        ],
      ),
    );
  }
}

class _Entry extends ConsumerStatefulWidget {
  const _Entry({required this.prompt, required this.line, super.key});

  final String prompt;
  final ConsoleLine line;

  @override
  ConsumerState<_Entry> createState() => _EntryState();
}

class _EntryState extends ConsumerState<_Entry> {
  bool _unfolded = false;

  /// Read once per fold, as every command after this one rebuilds the entry.
  late List<AnsiLine> _shown = _read();

  late final int _rowCount = '\n'.allMatches(widget.line.output).length + 1;

  List<AnsiLine> _read() =>
      readAnsiLines(widget.line.output, limit: _unfolded ? null : _foldedLines);

  void _toggle() => setState(() {
    _unfolded = !_unfolded;
    _shown = _read();
  });

  /// The whole output, whatever is folded.
  void _copy(AppLocalizations l10n) {
    final line = widget.line;
    final output = readAnsiLines(line.output).map((row) => row.text).join('\n');
    unawaited(copyText(ref, l10n, '\$ ${line.command}\n$output'.trimRight()));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final line = widget.line;

    return _EntryBody(
      prompt: widget.prompt,
      command: line.command,
      trailing: [
        if (line.failed) _ExitCode(code: line.exitCode),
        AppIconButton(
          icon: AppIcons.copy,
          tooltip: l10n.commonCopy,
          compact: true,
          onPressed: () => _copy(l10n),
        ),
      ],
      children: [
        if (line.output.isNotEmpty)
          AnsiText(
            lines: _shown,
            color: line.failed ? colors.warning : colors.textPrimary,
          ),
        if (_rowCount > _foldedLines)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppButton(
              label: _unfolded
                  ? l10n.hostStatusConsoleCollapse
                  : l10n.hostStatusConsoleShowAll(_rowCount),
              variant: AppButtonVariant.text,
              onPressed: _toggle,
            ),
          ),
        if (line.stopped || line.timedOut)
          Text(
            line.stopped
                ? l10n.hostStatusConsoleStoppedByHand
                : l10n.hostStatusConsoleStopped,
            style: context.typography.label.copyWith(color: colors.textMuted),
          ),
      ],
    );
  }
}

/// The only part of the screen that rebuilds per chunk of output.
class _RunningEntry extends ConsumerWidget {
  const _RunningEntry({
    required this.serverId,
    required this.prompt,
    required this.command,
  });

  final String serverId;
  final String prompt;
  final String command;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(hostConsoleLiveProvider(serverId));

    return _EntryBody(
      prompt: prompt,
      command: command,
      trailing: [
        SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: context.colors.accentText,
          ),
        ),
      ],
      children: [
        ValueListenableBuilder<List<AnsiLine>>(
          valueListenable: live.lines,
          builder: (context, lines, _) => lines.isEmpty
              ? const SizedBox.shrink()
              : AnsiText(
                  lines: lines.sublist(
                    math.max(0, lines.length - _foldedLines),
                  ),
                  color: context.colors.textPrimary,
                  selectable: false,
                ),
        ),
      ],
    );
  }
}

class _EntryBody extends StatelessWidget {
  const _EntryBody({
    required this.prompt,
    required this.command,
    required this.trailing,
    required this.children,
  });

  final String prompt;
  final String command;
  final List<Widget> trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mono = context.typography.mono;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SelectableText.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$prompt ',
                      style: mono.copyWith(color: colors.accentText),
                    ),
                    TextSpan(
                      text: command,
                      style: mono.copyWith(color: colors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
            for (final widget in trailing) ...[
              SizedBox(width: context.spacing.sm),
              widget,
            ],
          ],
        ),
        for (final child in children)
          Padding(
            padding: EdgeInsets.only(top: context.spacing.xs),
            child: child,
          ),
      ],
    );
  }
}

class _ExitCode extends StatelessWidget {
  const _ExitCode({required this.code});

  final int code;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: colors.warning),
        borderRadius: context.radii.smAll,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: context.spacing.xs),
        child: Text(
          AppLocalizations.of(context).hostStatusConsoleExitCode(code),
          style: context.typography.mono.copyWith(color: colors.warning),
        ),
      ),
    );
  }
}
