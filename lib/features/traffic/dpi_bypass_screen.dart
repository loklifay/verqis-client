import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/traffic/dpi_engine.dart';
import '../../data/traffic/dpi_presets.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/traffic/dpi_handshake_sketch.dart';
import '../../domain/traffic/dpi_service.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../home/connection_providers.dart';
import '../settings/experimental_confirm.dart';
import '../settings/settings_providers.dart';
import '../../data/traffic/session_dpi.dart';
import '../../domain/protocol/vpn_protocol.dart';
import 'dpi_auto_providers.dart';
import 'dpi_bypass_actions.dart';
import 'dpi_engine_card.dart';
import 'dpi_engine_providers.dart';
import 'dpi_preset_labels.dart';
import 'dpi_probe_card.dart';
import 'dpi_strategy_adoption.dart';
import 'dpi_strategy_return.dart';
import 'session_dpi_providers.dart';
import 'telegram_community_providers.dart';
import 'telegram_relay_cards.dart';
import 'traffic_providers.dart';

/// The hub: what is on and how, the services, the set and the search for one.
/// Each technique on its own lives a screen deeper.
class DpiBypassScreen extends ConsumerStatefulWidget {
  const DpiBypassScreen({super.key});

  @override
  ConsumerState<DpiBypassScreen> createState() => _DpiBypassScreenState();
}

class _DpiBypassScreenState extends ConsumerState<DpiBypassScreen> {
  final GlobalKey _services = GlobalKey(debugLabel: 'services');
  final GlobalKey _strategy = GlobalKey(debugLabel: 'strategy');

  /// One component block at a time, above the stage while it wants something
  /// and among the groups once installed. The key carries its state across.
  final GlobalKey _engine = GlobalKey(debugLabel: 'engine');

  void _bringIntoView(GlobalKey key) {
    final target = key.currentContext;
    if (target == null) return;
    final motion = context.motion;
    unawaited(
      Scrollable.ensureVisible(
        target,
        alignment: 0.1,
        duration: motion.screen,
        curve: motion.standard,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final enabled = ref.watch(dpiBypassEnabledControllerProvider);
    // Techniques only the Android router has are not offered on desktop.
    final desktop = ref.watch(onDesktopHostProvider);
    final installed =
        desktop &&
        ref.watch(dpiEngineControllerProvider).value?.component ==
            DpiComponent.installed;
    final engine = KeyedSubtree(key: _engine, child: const DpiEngineCard());

    return AppScreen(
      title: l10n.commonAlphaOf(l10n.screenDpiBypass),
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (enabled && desktop && !installed) ...[
            engine,
            SizedBox(height: spacing.lg),
          ],
          AppSectionColumns.single(
            blocks: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingAnchor(
                    link: SettingLink.dpiBypassEnabled,
                    child: _Stage(
                      desktop: desktop,
                      onStrategy: () => _bringIntoView(_strategy),
                      onServices: () => _bringIntoView(_services),
                      onEngine: () => _bringIntoView(_engine),
                    ),
                  ),
                  if (enabled && !desktop) const _StageNotes(),
                ],
              ),
              if (enabled) ...[
                SettingAnchor(
                  link: SettingLink.dpiBypassServices,
                  child: KeyedSubtree(
                    key: _services,
                    child: _Services(desktop: desktop),
                  ),
                ),
                KeyedSubtree(
                  key: _strategy,
                  child: _Strategy(desktop: desktop),
                ),
                const SettingAnchor(
                  link: SettingLink.dpiBypassProbe,
                  child: DpiProbeCard(),
                ),
                if (!desktop) const _Serverless(),
                if (installed) engine,
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// The switch, how the bypass stands, and once on, what it does to a
/// handshake and what it covers, each leading to its own group.
class _Stage extends ConsumerWidget {
  const _Stage({
    required this.desktop,
    required this.onStrategy,
    required this.onServices,
    required this.onEngine,
  });

  final bool desktop;
  final VoidCallback onStrategy;
  final VoidCallback onServices;
  final VoidCallback onEngine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final enabled = ref.watch(dpiBypassEnabledControllerProvider);
    final engine = desktop
        ? ref.watch(dpiEngineControllerProvider).value
        : null;
    final (status, tone) = _statusOf(
      ref,
      l10n,
      enabled: enabled,
      engine: engine,
    );
    final services =
        ref.watch(dpiServicesControllerProvider).length +
        (ref.watch(dpiTelegramRelayControllerProvider) ? 1 : 0);

    return AppStage(
      title: l10n.dpiBypassEnabled,
      status: status,
      tone: tone,
      value: enabled,
      onChanged: (value) =>
          unawaited(setDpiBypass(context, ref, enabled: value)),
      child: enabled
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppStageWell.picture(
                  picture: _StrategyPicture(
                    desktop: desktop,
                    strategy: ref.watch(dpiStrategyControllerProvider),
                  ),
                  onTap: onStrategy,
                ),
                SizedBox(height: spacing.sm),
                AppEvenRow(
                  children: [
                    AppStageWell(
                      icon: AppIcons.iconVideo,
                      title: l10n.dpiFactServices(services),
                      onTap: onServices,
                    ),
                    if (desktop)
                      _EngineWell(status: engine, onTap: onEngine)
                    else
                      AppStageWell(
                        icon: AppIcons.site,
                        title: l10n.dpiAutoListTitle,
                        detail: l10n.dpiAutoCount(_namesCount(ref)),
                        onTap: () =>
                            GoRouter.of(context)
                                .openSetting(SettingLink.dpiBypassNames),
                      ),
                  ],
                ),
              ],
            )
          : null,
    );
  }

  /// The session as it runs, not as the settings would raise it: a draft, a
  /// refused live edit or a component installed since changes nothing in it.
  (String, AppStatusTone) _statusOf(
    WidgetRef ref,
    AppLocalizations l10n, {
    required bool enabled,
    required DpiEngineStatus? engine,
  }) {
    final connected =
        ref.watch(connectionStateControllerProvider) ==
        ConnectionStatus.connected;
    final running = desktop
        ? ref.watch(dpiEngineStateControllerProvider)
        : DpiEngineState.off;
    final carrier = connected ? ref.watch(liveSessionDpiProvider) : null;
    if (!enabled) {
      final acts =
          carrier == SessionDpi.router ||
          carrier == SessionDpi.core ||
          connected && running == DpiEngineState.running;
      return acts
          ? (l10n.dpiStageStillWorks, AppStatusTone.warning)
          : (l10n.commonOff, AppStatusTone.neutral);
    }
    if (!connected) {
      final builtIn =
          desktop && ref.watch(nextSessionDpiProvider) == SessionDpi.core;
      return (builtIn ? null : _missing(l10n, engine)) ??
          (l10n.dpiStageWaiting, AppStatusTone.neutral);
    }
    return switch (running) {
      DpiEngineState.running => (
        l10n.dpiStageWorkingBy(l10n.dpiEngineName),
        AppStatusTone.good,
      ),
      DpiEngineState.starting => (
        l10n.dpiEngineStarting,
        AppStatusTone.neutral,
      ),
      DpiEngineState.failed ||
      DpiEngineState.blocked => (l10n.dpiStageFailed, AppStatusTone.warning),
      DpiEngineState.absent => (
        l10n.dpiStageNeedsEngine,
        AppStatusTone.warning,
      ),
      DpiEngineState.unsupported => (
        l10n.dpiStageUnsupported,
        AppStatusTone.warning,
      ),
      DpiEngineState.off => switch (carrier) {
        SessionDpi.router => (l10n.dpiStageWorking, AppStatusTone.good),
        SessionDpi.core => (
          l10n.dpiStageWorkingBy(l10n.serverProtocolXray),
          AppStatusTone.good,
        ),
        SessionDpi.none => _idle(ref, l10n, engine),
        // Without its config only a family no core serves can be told idle.
        null =>
          desktop && _routed(ref)
              ? _idle(ref, l10n, engine)
              : (l10n.dpiStageUnknown, AppStatusTone.neutral),
      },
    };
  }

  /// Nothing in the session bypasses: the component is missing, the engine
  /// cannot, or no rule asks for it.
  (String, AppStatusTone) _idle(
    WidgetRef ref,
    AppLocalizations l10n,
    DpiEngineStatus? engine,
  ) =>
      _missing(l10n, engine) ??
      (desktop || _routed(ref)
          ? (l10n.dpiStageIdle, AppStatusTone.neutral)
          : (l10n.dpiStageNotHere, AppStatusTone.warning));

  static (String, AppStatusTone)? _missing(
    AppLocalizations l10n,
    DpiEngineStatus? engine,
  ) => switch (engine?.component) {
    DpiComponent.absent ||
    DpiComponent.blocked => (l10n.dpiStageNeedsEngine, AppStatusTone.warning),
    DpiComponent.unsupported => (
      l10n.dpiStageUnsupported,
      AppStatusTone.warning,
    ),
    DpiComponent.installed || DpiComponent.unknown || null => null,
  };

  bool _routed(WidgetRef ref) =>
      switch (ref.watch(runningSessionControllerProvider)?.protocol) {
        VpnProtocol.awg || VpnProtocol.wireGuard || VpnProtocol.local => true,
        _ => false,
      };
}

int _namesCount(WidgetRef ref) {
  final manual = ref.watch(dpiManualNamesControllerProvider);
  return {
    ...manual,
    for (final learned in ref.watch(dpiAutoNamesControllerProvider))
      learned.name,
  }.length;
}

class _EngineWell extends StatelessWidget {
  const _EngineWell({required this.status, required this.onTap});

  final DpiEngineStatus? status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (icon, detail, tone) = switch (status) {
      null => (AppIcons.download, null, AppStatusTone.neutral),
      DpiEngineStatus(component: DpiComponent.installed, :final version) => (
        AppIcons.success,
        version,
        AppStatusTone.neutral,
      ),
      DpiEngineStatus(component: DpiComponent.absent) => (
        AppIcons.download,
        l10n.dpiEngineAbsentShort,
        AppStatusTone.warning,
      ),
      DpiEngineStatus(component: DpiComponent.blocked) => (
        AppIcons.warning,
        l10n.dpiEngineBlockedShort,
        AppStatusTone.warning,
      ),
      DpiEngineStatus(component: DpiComponent.unsupported) => (
        AppIcons.error,
        l10n.dpiEngineUnsupportedShort,
        AppStatusTone.warning,
      ),
      DpiEngineStatus(component: DpiComponent.unknown) => (
        AppIcons.info,
        l10n.dpiEngineUnknown,
        AppStatusTone.neutral,
      ),
    };
    return AppStageWell(
      icon: icon,
      title: l10n.dpiEngineName,
      detail: detail,
      tone: tone,
      onTap: onTap,
    );
  }
}

/// The set drawn on a site's name: where it is cut, which piece comes late
/// and what decoy goes first.
class _StrategyPicture extends StatelessWidget {
  const _StrategyPicture({required this.strategy, required this.desktop});

  final DpiStrategy strategy;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final preset = DpiPreset.of(strategy);
    final (title, line) = switch (preset) {
      _ when strategy.isEmpty => (l10n.dpiPresetOff, l10n.dpiPresetOffNote),
      final DpiPreset ready? => (
        dpiPresetTitle(ready, l10n),
        dpiPresetNote(ready, l10n, onDesktop: desktop),
      ),
      null => (l10n.dpiPresetCustom, dpiStrategyLabel(strategy, l10n)),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: _NamePieces(
            pieces: namePiecesOf(strategy.tls, marked: preset != null),
          ),
        ),
        SizedBox(height: spacing.md),
        Text(title, style: typography.body.copyWith(color: colors.textPrimary)),
        Text(
          line,
          style: typography.label.copyWith(color: colors.textSecondary),
        ),
      ],
    );
  }
}

/// A piece of the site's name as it leaves, in the order it arrives.
@immutable
final class NamePiece {
  const NamePiece(this.text, {this.marked = false, this.joined = false});

  final String text;

  /// The piece the set is about: the one sent alone, the one coming late, or
  /// the decoy.
  final bool marked;

  /// In the same packet as the piece before, past a TLS record boundary.
  final bool joined;

  @override
  bool operator ==(Object other) =>
      other is NamePiece &&
      other.text == text &&
      other.marked == marked &&
      other.joined == joined;

  @override
  int get hashCode => Object.hash(text, marked, joined);

  @override
  String toString() => '${marked ? '*' : ''}${joined ? '|' : ''}$text';
}

/// The bytes a TLS record header puts into the stream it splits.
const int _recordHeader = 5;

/// [stream] applied to `example.com` as the manual setup's sketch applies it.
/// Without [marked], nothing is singled out: a set edited by hand can do more
/// than pieces of a name show.
@visibleForTesting
List<NamePiece> namePiecesOf(DpiStream stream, {bool marked = true}) {
  final sketch = DpiHandshakeSketch.of(stream);
  const name = DpiHandshakeSketch.name;
  final headers = sketch.records.toSet();
  final runs = <({String text, DpiPieceKind kind, bool joined})>[];
  var text = StringBuffer();
  var offset = sketch.nameStart;
  int? piece;
  var joined = false;
  for (var index = 0; index < name.length; index++) {
    var record = false;
    while (headers.contains(offset)) {
      offset += _recordHeader;
      record = true;
    }
    final at = sketch.pieces.indexWhere(
      (each) => each.start <= offset && offset < each.end,
    );
    if (piece != null && (record || at != piece)) {
      runs.add((text: '$text', kind: _kindOf(sketch, piece), joined: joined));
      text = StringBuffer();
      joined = at == piece;
    }
    piece = at;
    text.write(name[index]);
    offset++;
  }
  runs.add((text: '$text', kind: _kindOf(sketch, piece), joined: joined));

  if (runs.any((run) => run.kind == DpiPieceKind.decoy)) {
    final decoyName = stream.fakeName;
    return [
      for (final run in runs)
        if (run.kind == DpiPieceKind.decoy) ...[
          NamePiece(decoyName.isEmpty ? run.text : decoyName, marked: marked),
          NamePiece(run.text),
        ] else
          NamePiece(run.text, joined: run.joined),
    ];
  }
  if (runs.any((run) => run.kind == DpiPieceKind.late)) {
    return [
      for (final run in runs)
        if (run.kind != DpiPieceKind.late) NamePiece(run.text),
      for (final run in runs)
        if (run.kind == DpiPieceKind.late) NamePiece(run.text, marked: marked),
    ];
  }
  return [
    for (final (index, run) in runs.indexed)
      NamePiece(
        run.text,
        marked: marked && index == 0 && runs.length > 1,
        joined: run.joined,
      ),
  ];
}

DpiPieceKind _kindOf(DpiHandshakeSketch sketch, int? piece) =>
    piece == null || piece < 0 ? DpiPieceKind.plain : sketch.pieces[piece].kind;

class _NamePieces extends StatelessWidget {
  const _NamePieces({required this.pieces});

  final List<NamePiece> pieces;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final radius = context.radii.smAll;
    final mono = context.typography.mono;

    // A domain name reads left to right in any language.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: spacing.xs,
        children: [
          for (final (index, piece) in pieces.indexed) ...[
            if (index > 0)
              piece.joined
                  ? const SizedBox(width: 2)
                  : Padding(
                      padding: EdgeInsets.symmetric(horizontal: spacing.xs),
                      child: Icon(
                        AppIcons.splitTunneling,
                        size: AppIconSize.sm,
                        color: colors.textMuted,
                      ),
                    ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: piece.marked ? colors.accent : colors.surfaceRaised,
                borderRadius: radius,
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: spacing.sm,
                  vertical: spacing.xs,
                ),
                child: Text(
                  piece.text,
                  style: mono.copyWith(
                    color: piece.marked ? colors.onAccent : colors.textPrimary,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Under the stage on Android: where the bypass reaches.
class _StageNotes extends StatelessWidget {
  const _StageNotes();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppHint(title: l10n.dpiBypassScope),
          AppHint(title: l10n.dpiEchNote),
        ],
      ),
    );
  }
}

/// Telegram sits with the services though it is a relay: to somebody turning
/// services on, it is one more.
class _Services extends ConsumerStatefulWidget {
  const _Services({required this.desktop});

  final bool desktop;

  @override
  ConsumerState<_Services> createState() => _ServicesState();
}

class _ServicesState extends ConsumerState<_Services> {
  final TextEditingController _fronting = TextEditingController();
  final TextEditingController _workers = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fronting.text = ref.read(dpiTelegramFrontingControllerProvider).join(', ');
    _workers.text = ref.read(dpiTelegramWorkersControllerProvider).join(', ');
  }

  @override
  void dispose() {
    _fronting.dispose();
    _workers.dispose();
    super.dispose();
  }

  Future<void> _shareCommunity({required bool enabled}) async {
    await ref
        .read(dpiTelegramCommunityControllerProvider.notifier)
        .set(enabled: enabled);
    if (!enabled) return;
    await ref
        .read(telegramCommunityDomainsControllerProvider.notifier)
        .refreshIfDue();
  }

  /// A refusal still turns the service on, without the fake.
  Future<void> _setService(DpiService service, {required bool enabled}) async {
    if (enabled && service.strategy.fakesStream) {
      await confirmExperimental(
        context,
        ref,
        ExperimentalFeature.dpiFakeStream,
      );
      if (!mounted) return;
    }
    await ref
        .read(dpiServicesControllerProvider.notifier)
        .set(service, enabled: enabled);
  }

  /// On the desktop the port needs credentials before the service may open it.
  Future<void> _setRelay({required bool enabled}) async {
    if (enabled && widget.desktop) {
      await ref
          .read(dpiTelegramPortControllerProvider.notifier)
          .ensureCredentials();
    }
    await ref
        .read(dpiTelegramRelayControllerProvider.notifier)
        .set(enabled: enabled);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final chosen = ref.watch(dpiServicesControllerProvider);
    final relay = ref.watch(dpiTelegramRelayControllerProvider);
    final skipsFake =
        chosen.any((service) => service.strategy.fakesStream) &&
        !ref
            .watch(experimentalAcceptanceControllerProvider)
            .contains(ExperimentalFeature.dpiFakeStream);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSection(
          label: l10n.dpiServicesTitle,
          footnote: skipsFake
              ? AppHint(title: l10n.dpiAutoStrategySkipsFake)
              : null,
          child: AppToggleGrid(
            children: [
              for (final service in DpiService.values)
                AppToggleTile(
                  icon: switch (service) {
                    DpiService.youtube => AppIcons.iconVideo,
                    DpiService.discord => AppIcons.iconPlay,
                  },
                  title: switch (service) {
                    DpiService.youtube => l10n.dpiServiceYoutube,
                    DpiService.discord => l10n.dpiServiceDiscord,
                  },
                  description: switch (service) {
                    DpiService.youtube => l10n.dpiServiceYoutubeNote,
                    DpiService.discord => l10n.dpiServiceDiscordNote,
                  },
                  value: chosen.contains(service),
                  onChanged: (value) =>
                      unawaited(_setService(service, enabled: value)),
                ),
              SettingAnchor(
                link: SettingLink.dpiBypassTelegram,
                child: AppToggleTile(
                  icon: AppIcons.iconChat,
                  title: l10n.dpiServiceTelegram,
                  description: widget.desktop
                      ? l10n.dpiServiceTelegramDesktopNote
                      : l10n.dpiServiceTelegramNote,
                  value: relay,
                  onChanged: (value) => unawaited(_setRelay(enabled: value)),
                ),
              ),
            ],
          ),
        ),
        AppReveal(
          child: relay
              ? Padding(
                  padding: EdgeInsets.only(top: spacing.lg),
                  child: AppSection(
                    label: l10n.dpiServiceTelegram,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.desktop) ...[
                          const TelegramPortCard(),
                          SizedBox(height: spacing.md),
                        ],
                        AppCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              AppTextField(
                                header: l10n.dpiTelegramFronting,
                                literal: true,
                                helper: l10n.dpiTelegramFrontingHelper,
                                hint: 'example.com',
                                controller: _fronting,
                                onChanged: (text) => unawaited(
                                  ref
                                      .read(
                                        dpiTelegramFrontingControllerProvider
                                            .notifier,
                                      )
                                      .set(_listed(text)),
                                ),
                              ),
                              SizedBox(height: spacing.md),
                              AppTextField(
                                header: l10n.dpiTelegramWorkers,
                                literal: true,
                                helper: l10n.dpiTelegramWorkersHelper,
                                hint: 'relay.name.workers.dev',
                                controller: _workers,
                                onChanged: (text) => unawaited(
                                  ref
                                      .read(
                                        dpiTelegramWorkersControllerProvider
                                            .notifier,
                                      )
                                      .set(_listed(text)),
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: spacing.md),
                        AppCard(
                          padding: EdgeInsets.zero,
                          child: AppSwitchTile(
                            title: l10n.dpiTelegramCommunity,
                            icon: AppIcons.community,
                            subtitle: l10n.dpiTelegramCommunityNote,
                            value: ref.watch(
                              dpiTelegramCommunityControllerProvider,
                            ),
                            onChanged: (value) =>
                                unawaited(_shareCommunity(enabled: value)),
                          ),
                        ),
                        SizedBox(height: spacing.sm),
                        AppHint(title: l10n.dpiTelegramCommunityPrivacy),
                        SizedBox(height: spacing.md),
                        const TelegramCheckCard(),
                      ],
                    ),
                  ),
                )
              : null,
        ),
      ],
    );
  }

  static List<String> _listed(String text) => text.split(RegExp(r'[\s,]+'));
}

/// The ready sets, the one this screen has no name for, and the way to the
/// techniques one by one.
class _Strategy extends ConsumerWidget {
  const _Strategy({required this.desktop});

  final bool desktop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final strategy = ref.watch(dpiStrategyControllerProvider);
    final ranking = ref.watch(dpiClimbOrderControllerProvider);
    final custom = !strategy.isEmpty && DpiPreset.of(strategy) == null;
    // The climb moves only names the serverless session learned.
    final climbs = !desktop && ref.watch(dpiAutoLearnControllerProvider);
    final skipsFake = climbs && _AutoStrategy.skipsFake(ref);

    String? captionOf(DpiStrategy option, String? caption) => switch ((
      ranking.indexOf(option),
      caption,
    )) {
      (-1, _) => caption,
      (final index, null) => l10n.dpiPresetRankedAlone(index + 1),
      (final index, final String text) => l10n.dpiPresetRanked(index + 1, text),
    };

    return AppSection(
      label: l10n.dpiPresetsTitle,
      footnote: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppHint(title: l10n.dpiPresetsNote),
          if (skipsFake) AppHint(title: l10n.dpiAutoStrategySkipsFake),
        ],
      ),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppChoiceList<DpiStrategy>(
              choices: [
                AppChoice(
                  value: DpiStrategy.none,
                  title: l10n.dpiPresetOff,
                  description: l10n.dpiPresetOffNote,
                ),
                for (final preset in DpiPreset.values)
                  AppChoice(
                    value: preset.strategy,
                    title: dpiPresetTitle(preset, l10n),
                    caption: captionOf(
                      preset.strategy,
                      dpiPresetCaption(preset, l10n),
                    ),
                    description: dpiPresetNote(
                      preset,
                      l10n,
                      onDesktop: desktop,
                    ),
                  ),
                if (custom)
                  AppChoice(
                    value: strategy,
                    title: l10n.dpiPresetCustom,
                    caption: captionOf(strategy, null),
                    description: dpiStrategyLabel(strategy, l10n),
                  ),
              ],
              value: strategy,
              onChanged: (chosen) =>
                  unawaited(applyDpiStrategy(context, ref, chosen)),
            ),
            const _PreviousStrategy(),
            if (climbs) const _AutoStrategy(),
            AppNavigationTile(
              title: l10n.dpiManualTitle,
              icon: AppIcons.manualSetup,
              onTap: () =>
                  GoRouter.of(context).openSetting(SettingLink.dpiBypassManual),
            ),
          ],
        ),
      ),
    );
  }
}

/// The way back outlasts the toast: a call takes longer to judge a set by.
class _PreviousStrategy extends ConsumerWidget {
  const _PreviousStrategy();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final previous = ref.watch(previousDpiStrategyProvider);
    return AppReveal(
      child: previous == null
          ? null
          : AppListTile(
              icon: AppIcons.undo,
              title: l10n.dpiStrategyPrevious,
              subtitle: dpiStrategyLabel(previous, l10n),
              trailing: TextButton(
                onPressed: () => unawaited(
                  returnDpiStrategy(
                    ProviderScope.containerOf(context, listen: false),
                    l10n,
                  ),
                ),
                child: Text(l10n.commonUndo),
              ),
            ),
    );
  }
}

/// Everything here acts only where no server is: one label says so.
class _Serverless extends ConsumerWidget {
  const _Serverless();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppSection(
      label: l10n.dpiServerlessTitle,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingAnchor(
              link: SettingLink.dpiBypassEverything,
              child: AppSwitchTile(
                title: l10n.dpiBypassEverything,
                icon: AppIcons.dns,
                subtitle: l10n.dpiBypassEverythingNote,
                value: ref.watch(dpiBypassEverythingControllerProvider),
                onChanged: (value) => unawaited(
                  ref
                      .read(dpiBypassEverythingControllerProvider.notifier)
                      .set(enabled: value),
                ),
              ),
            ),
            SettingAnchor(
              link: SettingLink.dpiBypassAuto,
              child: AppSwitchTile(
                title: l10n.dpiAutoTitle,
                icon: AppIcons.remembered,
                subtitle: l10n.dpiAutoNote,
                value: ref.watch(dpiAutoLearnControllerProvider),
                onChanged: (value) => unawaited(
                  ref
                      .read(dpiAutoLearnControllerProvider.notifier)
                      .set(enabled: value),
                ),
              ),
            ),
            AppNavigationTile(
              title: l10n.dpiAutoListTitle,
              icon: AppIcons.namedList,
              subtitle: l10n.dpiAutoCount(_namesCount(ref)),
              onTap: () =>
                  GoRouter.of(context).openSetting(SettingLink.dpiBypassNames),
            ),
          ],
        ),
      ),
    );
  }
}

/// Moving up the climb on its own. A set of the climb that fakes the stream is
/// left out until that price is accepted, which is asked here.
class _AutoStrategy extends ConsumerWidget {
  const _AutoStrategy();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final order = ref.watch(dpiClimbOrderControllerProvider);
    return AppSwitchTile(
      title: l10n.dpiAutoStrategyTitle,
      icon: AppIcons.autoPick,
      subtitle: order.isEmpty
          ? l10n.dpiAutoStrategyNote
          : l10n.dpiAutoStrategyRankedNote,
      value: ref.watch(dpiAutoStrategyControllerProvider),
      onChanged: (value) => unawaited(_set(context, ref, enabled: value)),
    );
  }

  /// Climbing, with a set that fakes left without its fake.
  static bool skipsFake(WidgetRef ref) =>
      ref.watch(dpiAutoStrategyControllerProvider) &&
      _faking(ref.watch(dpiClimbOrderControllerProvider)) &&
      !ref
          .watch(experimentalAcceptanceControllerProvider)
          .contains(ExperimentalFeature.dpiFakeStream);

  static bool _faking(List<DpiStrategy> order) =>
      dpiClimbOf(order).any((strategy) => strategy.fakesStream);

  /// A refusal still turns the climb on, without the sets that fake.
  static Future<void> _set(
    BuildContext context,
    WidgetRef ref, {
    required bool enabled,
  }) async {
    if (enabled && _faking(ref.read(dpiClimbOrderControllerProvider))) {
      await confirmExperimental(
        context,
        ref,
        ExperimentalFeature.dpiFakeStream,
      );
      if (!context.mounted) return;
    }
    await ref
        .read(dpiAutoStrategyControllerProvider.notifier)
        .set(enabled: enabled);
  }
}
