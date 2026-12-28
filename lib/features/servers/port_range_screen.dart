import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/config/port_range_codec.dart';
import '../../domain/server/port_forwarding.dart';
import '../../domain/server/port_range.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../home/connection_providers.dart';
import 'missing_server_screen.dart';
import 'port_labels.dart';
import 'server_labels.dart';
import 'server_patch_write.dart';
import 'server_patches_providers.dart';
import 'servers_providers.dart';

/// The band is the patch: setting it applies the patch, removing it removes it.
class PortRangeScreen extends ConsumerStatefulWidget {
  const PortRangeScreen({
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final String serverId;
  final String containerName;

  @override
  ConsumerState<PortRangeScreen> createState() => _PortRangeScreenState();
}

class _PortRangeScreenState extends ConsumerState<PortRangeScreen> {
  late final ServerPortRange _stored =
      decodePortRange(
        _container()?.settingsOfPatch(ServerPatchId.portRange) ?? const {},
      ) ??
      suggestedPortRange();

  late final TextEditingController _band = TextEditingController(
    text: '${_stored.ports}',
  )..addListener(() => setState(() => _bandError = null));

  late final TextEditingController _port = TextEditingController(
    text: '${_stored.chosenPort}',
  )..addListener(() => setState(() => _portError = null));

  late final TextEditingController _periods = TextEditingController(
    text:
        '${_stored.hopping.minPeriod.inSeconds}-'
        '${_stored.hopping.maxPeriod.inSeconds}',
  )..addListener(() => setState(() => _periodsError = null));

  late PortSelection _selection = _stored.selection;
  late bool _hopping = _stored.hopping.enabled;

  String? _bandError;
  String? _portError;
  String? _periodsError;

  bool get _hops => _hopping && _selection == PortSelection.random;

  @override
  void dispose() {
    _band.dispose();
    _port.dispose();
    _periods.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final opened = ref.watch(
      tunnelContainerProvider(widget.serverId, widget.containerName),
    );
    if (opened == null) {
      return MissingServerScreen(
        title: l10n.screenPortRange,
        icon: AppIcons.splitTunneling,
      );
    }

    final applied = decodePortRange(
      opened.container.settingsOfPatch(ServerPatchId.portRange),
    );
    final busy = ref
        .watch(serverPatchesControllerProvider(widget.serverId))
        .isLoading;
    final typed = parsePortList(_band.text);
    final band = typed.isValid && typed.ranges.length == 1
        ? typed.ranges.first
        : null;

    return AppScreen(
      title: l10n.screenPortRange,
      subtitle: entranceSubtitle(opened.server, opened.container, l10n),
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppStage(
                title: l10n.portRangeStage,
                status: switch (applied) {
                  final ServerPortRange range =>
                    '${range.ports} · ${l10n.portRangeCount(range.ports.length)}',
                  null => l10n.portRangeEmpty,
                },
                tone: applied == null
                    ? AppStatusTone.neutral
                    : AppStatusTone.good,
                child: applied?.hopPlan == null
                    ? null
                    : _HoppingSession(serverId: widget.serverId),
              ),
              AppHint(title: l10n.portRangeHint, text: l10n.portRangeStock),
            ],
          ),
          AppSection(
            label: l10n.portRangePorts,
            action: applied == null
                ? null
                : AppButton(
                    label: l10n.portRangeRemove,
                    icon: AppIcons.delete,
                    variant: AppButtonVariant.text,
                    onPressed: busy ? null : () => unawaited(_remove(applied)),
                  ),
            footnote: AppHint(
              title: l10n.patchPortRangeWarning,
              text: l10n.serverFirewallNotice,
              rememberAs: 'port-range-firewall',
            ),
            child: AppCard(
              padding: EdgeInsets.fromLTRB(
                spacing.lg,
                spacing.lg,
                spacing.lg,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: AppTextField(
                          controller: _band,
                          hint: l10n.portRangePortsHint,
                          helper: band == null
                              ? null
                              : l10n.portRangeCount(band.length),
                          errorText: _bandError,
                          monospace: true,
                          keyboardType: TextInputType.number,
                        ),
                      ),
                      SizedBox(width: spacing.sm),
                      AppButton(
                        label: l10n.commonApply,
                        variant: AppButtonVariant.tonal,
                        loading: busy,
                        onPressed: busy ? null : () => unawaited(_apply(l10n)),
                      ),
                    ],
                  ),
                  SizedBox(height: spacing.lg),
                  AppChoiceTiles<PortSelection>(
                    flush: true,
                    choices: [
                      AppChoice(
                        value: PortSelection.random,
                        title: l10n.portRangeSelectionRandom,
                        description: l10n.portRangeSelectionRandomHint,
                      ),
                      AppChoice(
                        value: PortSelection.fixed,
                        title: l10n.portRangeSelectionFixed,
                        description: l10n.portRangeSelectionFixedHint,
                      ),
                    ],
                    value: _selection,
                    onChanged: (selection) =>
                        setState(() => _selection = selection),
                  ),
                  if (_selection == PortSelection.fixed) ...[
                    SizedBox(height: spacing.md),
                    AppTextField(
                      controller: _port,
                      header: l10n.portRangeFixedPort,
                      errorText: _portError,
                      monospace: true,
                      keyboardType: TextInputType.number,
                    ),
                  ],
                  SizedBox(height: spacing.sm),
                  AppSwitchTile(
                    flush: true,
                    title: l10n.portRangeHopping,
                    subtitle: _selection == PortSelection.fixed
                        ? l10n.portRangeHoppingFixed
                        : l10n.portRangeHoppingHint,
                    value: _hops,
                    onChanged: _selection == PortSelection.fixed
                        ? null
                        : (value) => setState(() => _hopping = value),
                  ),
                  if (_hops) ...[
                    AppTextField(
                      controller: _periods,
                      header: l10n.portRangeHoppingPeriod,
                      hint: l10n.portRangeHoppingPeriodHint,
                      errorText: _periodsError,
                      monospace: true,
                      keyboardType: TextInputType.number,
                    ),
                    SizedBox(height: spacing.lg),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _apply(AppLocalizations l10n) async {
    final parsed = parsePortList(_band.text);
    if (!parsed.isValid) {
      setState(
        () => _bandError = portListProblemText(
          parsed.problem ?? PortListProblem.empty,
          parsed.detail,
          l10n,
        ),
      );
      return;
    }
    // The rule is a single `--dport from:to`.
    if (parsed.ranges.length != 1) {
      setState(() => _bandError = l10n.portRangeErrorSingle);
      return;
    }

    final band = parsed.ranges.first;
    final port = int.tryParse(_port.text.trim());
    if (_selection == PortSelection.fixed &&
        (port == null || !band.contains(port))) {
      setState(
        () => _portError = l10n.portRangeErrorOutside(_port.text.trim()),
      );
      return;
    }

    final periods = parseHopPeriods(_periods.text);
    if (_hops && periods == null) {
      setState(
        () => _periodsError = l10n.portRangeHoppingErrorPeriod(
          minimumHopPeriod.inSeconds,
          maximumHopPeriod.inSeconds,
        ),
      );
      return;
    }

    final scope = ProviderScope.containerOf(context, listen: false);
    final written = await _write(
      scope,
      l10n,
      ServerPortRange(
        ports: band,
        selection: _selection,
        fixedPort: _selection == PortSelection.fixed ? port : null,
        hopping: PortHopping(
          enabled: _hops,
          minPeriod: periods?.minPeriod ?? PortHopping.defaultMinPeriod,
          maxPeriod: periods?.maxPeriod ?? PortHopping.defaultMaxPeriod,
        ),
      ),
    );
    if (written) {
      scope.read(toastQueueProvider.notifier).success(l10n.portRangeSaved);
    }
  }

  /// Taken off at once: writing the same band back restores it, stock port
  /// and issued configs untouched either way.
  Future<void> _remove(ServerPortRange applied) async {
    final l10n = AppLocalizations.of(context);
    final scope = ProviderScope.containerOf(context, listen: false);
    if (!await _write(scope, l10n, null)) return;
    scope
        .read(toastQueueProvider.notifier)
        .undoable(
          l10n.portRangeRemoved,
          undoLabel: l10n.commonUndo,
          onUndo: () => unawaited(_write(scope, l10n, applied)),
        );
  }

  Future<bool> _write(
    ProviderContainer scope,
    AppLocalizations l10n,
    ServerPortRange? range,
  ) => writeServerPatches(
    scope,
    l10n,
    widget.serverId,
    working: l10n.portRangeWriting,
    write: (patches) => patches.setPortRange(widget.containerName, range),
  );

  ContainerConfig? _container() => ref
      .read(tunnelContainerProvider(widget.serverId, widget.containerName))
      ?.container;
}

/// Its own leaf selecting three fields, since samples arrive every second.
class _HoppingSession extends ConsumerWidget {
  const _HoppingSession({required this.serverId});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    if (!ref.watch(sessionRunsOnProvider(serverId))) {
      return const SizedBox.shrink();
    }

    final (port, hops, reverts) = ref.watch(
      tunnelStatisticsControllerProvider.select(
        (statistics) =>
            (statistics.hopPort, statistics.hops, statistics.hopReverts),
      ),
    );
    // Zero: the peer is not resolved yet, or the build does not hop.
    if (port == 0) return const SizedBox.shrink();

    return AppStageWell(
      icon: AppIcons.transport,
      title: l10n.portRangeHoppingNow('$port'),
      detail: reverts == 0
          ? l10n.portRangeHoppingHops(hops)
          : '${l10n.portRangeHoppingHops(hops)} · '
                '${l10n.portRangeHoppingReverts(reverts)}',
      tone: AppStatusTone.good,
    );
  }
}
