import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/server/server.dart';
import '../../domain/server/traffic_cover.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/limit_text.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_text_field.dart';
import '../home/connection_providers.dart';
import 'missing_server_screen.dart';
import 'servers_providers.dart';

/// Nothing here touches the server: any Linux answers the echo.
class TrafficCoverScreen extends ConsumerStatefulWidget {
  const TrafficCoverScreen({
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final String serverId;
  final String containerName;

  @override
  ConsumerState<TrafficCoverScreen> createState() => _TrafficCoverScreenState();
}

class _TrafficCoverScreenState extends ConsumerState<TrafficCoverScreen> {
  late final TrafficCover _stored = _container()?.cover ?? TrafficCover.off;

  late final TextEditingController _sizes = TextEditingController(
    text: '${_stored.minSize}-${_stored.maxSize}',
  )..addListener(() => setState(() => _sizesError = null));

  late final TextEditingController _periods = TextEditingController(
    text:
        '${_stored.minPeriod.inMilliseconds}-'
        '${_stored.maxPeriod.inMilliseconds}',
  )..addListener(() => setState(() => _periodsError = null));

  late final TextEditingController _quiet = TextEditingController(
    text: '${_stored.quietFor.inMilliseconds}',
  )..addListener(() => setState(() => _quietError = null));

  late CoverMode _mode = _stored.mode;

  String? _sizesError;
  String? _periodsError;
  String? _quietError;

  @override
  void dispose() {
    _sizes.dispose();
    _periods.dispose();
    _quiet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final opened = ref.watch(
      tunnelContainerProvider(widget.serverId, widget.containerName),
    );
    if (opened == null) {
      return MissingServerScreen(
        title: l10n.screenTrafficCover,
        icon: AppIcons.transport,
      );
    }
    final (:server, :container) = opened;

    final typed = _typed();

    return AppScreen(
      title: l10n.screenTrafficCover,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _CoverStage(serverId: widget.serverId, cover: container.cover),
              SizedBox(height: context.spacing.sm),
              AppHint(title: l10n.trafficCoverHint),
              AppHint(title: l10n.trafficCoverHonest),
            ],
          ),
          _Form(
            children: [
              AppSection(
                label: l10n.trafficCoverProfile,
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: AppChoiceList<CoverMode>(
                    choices: [
                      AppChoice(
                        value: CoverMode.off,
                        title: l10n.trafficCoverModeOff,
                      ),
                      AppChoice(
                        value: CoverMode.quiet,
                        title: l10n.trafficCoverModeQuiet,
                        caption: l10n.trafficCoverModeQuietCaption,
                        description: l10n.trafficCoverModeQuietHint,
                      ),
                      AppChoice(
                        value: CoverMode.steady,
                        title: l10n.trafficCoverModeSteady,
                        caption: l10n.trafficCoverModeSteadyCaption,
                        description: l10n.trafficCoverModeSteadyHint,
                      ),
                    ],
                    value: _mode,
                    onChanged: (mode) => setState(() => _mode = mode),
                  ),
                ),
              ),
              if (_mode != CoverMode.off)
                AppSection(
                  label: l10n.trafficCoverBounds,
                  footnote: AppHint(title: l10n.trafficCoverMetered),
                  child: AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppTextField(
                          controller: _sizes,
                          header: l10n.trafficCoverSizes,
                          hint: l10n.trafficCoverSizesHint,
                          errorText: _sizesError,
                          monospace: true,
                          keyboardType: TextInputType.number,
                        ),
                        SizedBox(height: context.spacing.md),
                        AppTextField(
                          controller: _periods,
                          header: l10n.trafficCoverPeriods,
                          hint: l10n.trafficCoverPeriodsHint,
                          errorText: _periodsError,
                          monospace: true,
                          keyboardType: TextInputType.number,
                        ),
                        if (_mode == CoverMode.quiet) ...[
                          SizedBox(height: context.spacing.md),
                          AppTextField(
                            controller: _quiet,
                            header: l10n.trafficCoverQuietFor,
                            hint: l10n.trafficCoverQuietForHint,
                            errorText: _quietError,
                            monospace: true,
                            keyboardType: TextInputType.number,
                          ),
                        ],
                        if (typed.isEnabled) ...[
                          SizedBox(height: context.spacing.lg),
                          Text(
                            _priceOf(l10n, typed),
                            style: context.typography.body,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              AppButton(
                label: l10n.commonApply,
                icon: AppIcons.check,
                expand: true,
                onPressed: () => _apply(l10n, server, container),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Falls back to the stored profile while a number is half typed.
  TrafficCover _typed() {
    final sizes = parseCoverBand(_sizes.text);
    final periods = parseCoverBand(_periods.text);
    final quiet = int.tryParse(_quiet.text.trim());
    final typed = TrafficCover(
      mode: _mode,
      minSize: sizes?.from ?? _stored.minSize,
      maxSize: sizes?.to ?? _stored.maxSize,
      minPeriod: Duration(milliseconds: periods?.from ?? 0),
      maxPeriod: Duration(milliseconds: periods?.to ?? 0),
      quietFor: Duration(
        milliseconds: quiet ?? _stored.quietFor.inMilliseconds,
      ),
    );
    return typed.isValid ? typed : _stored.copyWith(mode: _mode);
  }

  Future<void> _apply(
    AppLocalizations l10n,
    Server server,
    ContainerConfig container,
  ) async {
    var cover = TrafficCover.off;
    if (_mode != CoverMode.off) {
      final sizes = parseCoverBand(_sizes.text);
      if (sizes == null ||
          sizes.from < minimumCoverSize ||
          sizes.to > maximumCoverSize) {
        setState(
          () => _sizesError = l10n.trafficCoverErrorSizes(
            minimumCoverSize,
            maximumCoverSize,
          ),
        );
        return;
      }
      final periods = parseCoverBand(_periods.text);
      if (periods == null ||
          periods.from < minimumCoverPeriod.inMilliseconds ||
          periods.to > maximumCoverPeriod.inMilliseconds) {
        setState(
          () => _periodsError = l10n.trafficCoverErrorPeriods(
            minimumCoverPeriod.inMilliseconds,
            maximumCoverPeriod.inMilliseconds,
          ),
        );
        return;
      }
      final quiet = int.tryParse(_quiet.text.trim()) ?? -1;
      if (_mode == CoverMode.quiet &&
          (quiet < minimumCoverQuiet.inMilliseconds ||
              quiet > maximumCoverQuiet.inMilliseconds)) {
        setState(
          () => _quietError = l10n.trafficCoverErrorQuiet(
            minimumCoverQuiet.inMilliseconds,
            maximumCoverQuiet.inMilliseconds,
          ),
        );
        return;
      }
      cover = TrafficCover(
        mode: _mode,
        minSize: sizes.from,
        maxSize: sizes.to,
        minPeriod: Duration(milliseconds: periods.from),
        maxPeriod: Duration(milliseconds: periods.to),
        quietFor: Duration(milliseconds: quiet),
      );
    }

    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(serversControllerProvider.notifier)
        .replace(server.withContainer(container.copyWith(cover: cover)));
    switch (result) {
      case Success():
        toasts.success(l10n.trafficCoverSaved);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  ContainerConfig? _container() => ref
      .read(tunnelContainerProvider(widget.serverId, widget.containerName))
      ?.container;
}

/// The profile, the bounds that depend on it and the button that keeps both:
/// one block, so a wide window never parts them.
class _Form extends StatelessWidget {
  const _Form({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: context.spacing.lg,
    children: children,
  );
}

String _priceOf(AppLocalizations l10n, TrafficCover cover) {
  final volume = formatVolume(l10n, cover.bytesPerHour);
  return cover.mode == CoverMode.quiet
      ? l10n.trafficCoverCostQuiet(volume)
      : l10n.trafficCoverCost(volume);
}

/// What the tunnel sends besides the applications, with the profile in force.
/// Its own leaf selecting two fields, since samples arrive every second.
class _CoverStage extends ConsumerWidget {
  const _CoverStage({required this.serverId, required this.cover});

  final String serverId;
  final TrafficCover cover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final (reach, spent) = ref.watch(
      tunnelStatisticsControllerProvider.select(
        (statistics) => (statistics.coverReach, statistics.coverBytes),
      ),
    );
    final (status, tone) = switch (cover.isEnabled) {
      false => (l10n.trafficCoverModeOffHint, AppStatusTone.neutral),
      true when !ref.watch(sessionRunsOnProvider(serverId)) => (
        l10n.trafficCoverOffline,
        AppStatusTone.neutral,
      ),
      true => switch (reach) {
        CoverReach.silent => (l10n.trafficCoverSilent, AppStatusTone.warning),
        CoverReach.answering => (
          l10n.trafficCoverSpent(formatVolume(l10n, spent)),
          AppStatusTone.good,
        ),
        CoverReach.unknown => (
          l10n.trafficCoverChecking,
          AppStatusTone.neutral,
        ),
      },
    };

    return AppStage(
      title: l10n.trafficCoverStageTitle,
      status: status,
      tone: tone,
      child: cover.isEnabled
          ? AppStageWell(
              icon: AppIcons.transport,
              title: switch (cover.mode) {
                CoverMode.off => l10n.trafficCoverModeOff,
                CoverMode.quiet => l10n.trafficCoverModeQuiet,
                CoverMode.steady => l10n.trafficCoverModeSteady,
              },
              detail: _priceOf(l10n, cover),
            )
          : null,
    );
  }
}
