import 'dart:async';
import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/redaction.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/share/share_providers.dart';
import '../../data/tunnel/platform_logs.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/in_sight.dart';
import '../../shared/widgets/search_field.dart';
import '../../shared/widgets/text_panel.dart';
import '../traffic/traffic_providers.dart';
import 'logging_providers.dart';
import 'privacy_providers.dart';
import 'settings_providers.dart';

/// Reads one source at a time. The switch and how long the log is kept live
/// on the diagnostics screen above this one.
class LoggingScreen extends ConsumerStatefulWidget {
  const LoggingScreen({super.key});

  @override
  ConsumerState<LoggingScreen> createState() => _LoggingScreenState();
}

class _LoggingScreenState extends ConsumerState<LoggingScreen> with InSight {
  String? _text;
  AppFailure? _failure;
  String _query = '';
  bool _around = false;
  bool _loading = false;

  /// Where [_text] came from: a late answer for another source must neither
  /// show nor leave under this one's name.
  LogSource? _textSource;

  /// The [logAliasGeneration] [_text] was read under.
  int? _textAliases;
  int _reading = 0;

  /// Changes once the text on screen may not leave any more: a clear, another
  /// source or the log switched.
  int _handOff = 0;

  bool _clearing = false;

  bool _following = false;

  /// Rereads the source while followed and in sight, without the reading
  /// placeholder in between.
  Timer? _rereads;

  /// A tick while a reread is out is skipped.
  bool _rereading = false;

  final ScrollController _scroll = ScrollController();
  final FocusNode _search = FocusNode(debugLabel: 'log search');

  static const Duration _followEvery = Duration(seconds: 2);

  /// The source as this host has it: the desktop's tunnel writes into the
  /// service's ring.
  LogSource get _source => switch ((
    ref.read(logSourceControllerProvider),
    ref.read(onDesktopHostProvider),
  )) {
    (LogSource.tunnel, true) => LogSource.service,
    (LogSource.service, false) => LogSource.tunnel,
    (final source, _) => source,
  };

  /// Null while the text on screen is not the chosen source's.
  String? get _ready => !_loading && _textSource == _source ? _text : null;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  @override
  void dispose() {
    _rereads?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  _LogView? _view;

  /// The text [_masked] was redacted from, and the one being redacted apart.
  String? _maskedOf;
  String? _masked;
  String? _masking;

  /// Redacted on the way to the screen too under the streamer mode: a log line
  /// carries addresses with nothing marking them as such. The count is of the
  /// lines a search matched, null with no search.
  ({String text, int? found})? _shown({required bool redacted}) {
    final source = redacted ? _text ?? '' : _text;
    if (source == null) return null;
    final text = redacted ? _redactedOf(source) : source;
    if (text == null) return null;
    final view = switch (_view) {
      final _LogView kept when identical(kept.text, text) => kept,
      _ => _view = _LogView(text),
    };
    final needle = _query.trim().toLowerCase();
    if (needle.isEmpty) return (text: view.text, found: null);
    final matches = [
      for (var index = 0; index < view.lines.length; index++)
        if (view.lowered[index].contains(needle)) index,
    ];
    final shown = _around
        ? _excerpts(view.lines, matches)
        : [for (final index in matches) view.lines[index]];
    return (text: shown.join('\n'), found: matches.length);
  }

  static const int _linesAround = 2;
  static const String _gap = '---';

  /// The lines at [matches] with their neighbours, each line once, a [_gap]
  /// where some are left out between two excerpts.
  static List<String> _excerpts(List<String> lines, List<int> matches) {
    final shown = <String>[];
    var next = 0;
    for (final match in matches) {
      final from = max(next, match - _linesAround);
      final to = min(lines.length, match + _linesAround + 1);
      if (shown.isNotEmpty && from > next) shown.add(_gap);
      shown.addAll(lines.getRange(from, to));
      next = to;
    }
    return shown;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final colors = context.colors;
    final desktop = ref.watch(onDesktopHostProvider);
    final enabled = ref.watch(loggingEnabledControllerProvider);
    final redacted = ref.watch(privacyHidesProvider(PrivacyCategory.logs));
    ref
      ..watch(logSourceControllerProvider)
      ..listen(logSourceControllerProvider, (_, _) => unawaited(_read()))
      ..listen(loggingEnabledControllerProvider, (_, _) => unawaited(_read()));
    final source = _source;
    final shown = _shown(redacted: redacted);
    final text = _failure?.localized(l10n) ?? shown?.text;
    final found = _failure == null ? shown?.found : null;
    final ready = _ready != null;

    final actions = Row(
      children: [
        AppGlyphButton(
          icon: AppIcons.copy,
          color: colors.textSecondary,
          tooltip: l10n.commonCopy,
          onPressed: ready ? () => unawaited(_copy()) : null,
        ),
        AppGlyphButton(
          icon: AppIcons.exportConfig,
          color: colors.textSecondary,
          tooltip: l10n.loggingExport,
          onPressed: ready ? () => unawaited(_save()) : null,
        ),
        AppGlyphButton(
          icon: AppIcons.share,
          color: colors.textSecondary,
          tooltip: l10n.commonShare,
          onPressed: ready ? () => unawaited(_share()) : null,
        ),
        AppGlyphButton(
          icon: _following ? AppIcons.pause : AppIcons.resume,
          color: _following ? colors.accentText : colors.textSecondary,
          tooltip: _following ? l10n.loggingFollowStop : l10n.loggingFollow,
          onPressed: enabled ? _toggleFollowing : null,
        ),
        SizedBox(width: spacing.sm),
        Flexible(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: IntrinsicWidth(
              child: AppHoldButton(
                label: l10n.loggingClear,
                icon: AppIcons.delete,
                confirmTitle: l10n.loggingClearTitle,
                confirmMessage: l10n.loggingClearMessage,
                loading: _clearing,
                onConfirmed: _clearing ? null : () => unawaited(_clear()),
              ),
            ),
          ),
        ),
      ],
    );

    final Widget panel = enabled
        ? TextPanel(
            text: text,
            placeholder: switch ((_loading, text)) {
              (true, _) => l10n.loggingReading,
              (_, final String value) when value.trim().isEmpty =>
                l10n.loggingEmpty,
              _ => null,
            },
            reverse: true,
            controller: _scroll,
            highlight: _query.trim(),
            bottomAction: _ToEnd(controller: _scroll),
          )
        : DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceRaised,
              borderRadius: context.radii.mdAll,
            ),
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(horizontal: spacing.lg),
                child: AppEmptyState(
                  icon: AppIcons.logs,
                  title: l10n.loggingOffTitle,
                  message: _source == LogSource.service
                      ? l10n.loggingOffServiceMessage
                      : l10n.loggingOffMessage,
                  actionLabel: l10n.loggingTurnOn,
                  onAction: () => unawaited(
                    ref
                        .read(loggingEnabledControllerProvider.notifier)
                        .set(enabled: true),
                  ),
                ),
              ),
            ),
          );

    return AppScreen(
      title: l10n.screenLogging,
      wide: true,
      scrollable: false,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyF, control: true):
              _search.requestFocus,
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
            if (_ready != null) unawaited(_save());
          },
        },
        child: Focus(
          autofocus: !ref.watch(deviceTraitsControllerProvider).isTelevision,
          skipTraversal: true,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppSegmented<LogSource>(
                      segments: [
                        AppSegment(
                          value: LogSource.app,
                          label: l10n.loggingSourceApp,
                          icon: AppIcons.application,
                        ),
                        if (desktop)
                          AppSegment(
                            value: LogSource.service,
                            label: l10n.loggingSourceService,
                            icon: AppIcons.service,
                          )
                        else
                          AppSegment(
                            value: LogSource.tunnel,
                            label: l10n.loggingSourceTunnel,
                            icon: AppIcons.tunnel,
                          ),
                      ],
                      value: source,
                      onChanged: ref
                          .read(logSourceControllerProvider.notifier)
                          .select,
                    ),
                    SizedBox(height: spacing.md),
                    SearchField(
                      hint: l10n.loggingSearch,
                      monospace: true,
                      query: _query,
                      focusNode: _search,
                      privacy: PrivacyCategory.logs,
                      onQuery: (value) => setState(() => _query = value),
                      trailing: found == null
                          ? null
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  l10n.loggingSearchMatches(found),
                                  style: context.typography.label.copyWith(
                                    color: colors.textMuted,
                                  ),
                                ),
                                AppGlyphButton(
                                  icon: AppIcons.linesAround,
                                  color: _around
                                      ? colors.accentText
                                      : colors.textSecondary,
                                  tooltip: _around
                                      ? l10n.loggingContextHide
                                      : l10n.loggingContext,
                                  onPressed: () =>
                                      setState(() => _around = !_around),
                                ),
                              ],
                            ),
                    ),
                    SizedBox(height: spacing.sm),
                    actions,
                    SizedBox(height: spacing.sm),
                  ],
                ),
              ),
              // The panel takes what the window leaves, and a short window scrolls.
              SliverFillRemaining(
                hasScrollBody: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [Expanded(child: _PanelFloor(child: panel))],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _toggleFollowing() {
    setState(() => _following = !_following);
    _keepRereading(on: _following);
  }

  @override
  void onInSight({required bool inSight}) {
    if (!_following) return;
    _keepRereading(on: inSight);
    if (inSight) unawaited(_reread());
  }

  void _keepRereading({required bool on}) {
    _rereads?.cancel();
    _rereads = on
        ? Timer.periodic(_followEvery, (_) => unawaited(_reread()))
        : null;
  }

  Future<void> _reread() async {
    if (_loading || _rereading) return;
    _rereading = true;
    try {
      await _read(quietly: true);
    } finally {
      _rereading = false;
    }
  }

  /// Keeps the failure, not its text: [initState] has no [AppLocalizations].
  /// [quietly] leaves the text up while the next is read.
  Future<void> _read({bool quietly = false}) async {
    final reading = ++_reading;
    final source = _source;
    if (!quietly) {
      _handOff++;
      setState(() => _loading = true);
    }
    String? text;
    int? bytes;
    AppFailure? failure;
    try {
      // Not asked of the platform, as Android and the desktop service keep their own buffers.
      final bool keeping = ref.read(loggingEnabledControllerProvider);
      final channel = ref.read(tunnelChannelProvider);
      switch (source) {
        case LogSource.app:
          text = AppLogger.recent.join('\n');
        case LogSource.tunnel || LogSource.service:
          final logs = keeping ? await channel.logs() : PlatformLogs.none;
          text = logs.text;
          if (channel.boundsLogSize) bytes = logs.ownBytes;
      }
    } on AppFailure catch (error) {
      failure = error;
    }
    if (!mounted || reading != _reading) return;
    if (bytes != null) {
      ref.read(tunnelLogBytesProvider.notifier).measured(bytes);
    }
    final aliases = logAliasGeneration;
    // The redaction and the cut lines hang on the instance, not on the content.
    final unchanged =
        failure == null &&
        _failure == null &&
        source == _textSource &&
        aliases == _textAliases &&
        text == _text;
    if (quietly && unchanged) return;
    setState(() {
      _loading = false;
      _text = text;
      _textAliases = aliases;
      _textSource = source;
      _failure = failure;
    });
  }

  /// Null until a long text is redacted on another isolate, so the raw text never shows.
  String? _redactedOf(String text) {
    if (identical(_maskedOf, text)) return _masked;
    if (text.length < _redactApartFrom) {
      _maskedOf = text;
      return _masked = redactSensitive(text);
    }
    if (!identical(_masking, text)) {
      _masking = text;
      unawaited(_redactApart(text));
    }
    return null;
  }

  Future<void> _redactApart(String text) async {
    final masked = await _redact(text);
    if (!mounted || !identical(_masking, text)) return;
    setState(() {
      _maskedOf = text;
      _masked = masked;
    });
  }

  /// A long text goes to another isolate, and here only if that one failed.
  static Future<String> _redact(String text) async {
    if (text.length < _redactApartFrom) return redactSensitive(text);
    redactionsApart++;
    try {
      return await redactSensitiveApart(text);
    } on Object catch (error) {
      _logger.warning('The log was redacted here, not apart', error);
      return redactSensitive(text);
    } finally {
      redactionsApart--;
    }
  }

  /// Redacted again: the tunnel and the service write their own lines. Null
  /// once the log it was asked of is no longer the one here.
  Future<String?> _redacted() async {
    final text = _ready;
    if (text == null) return null;
    final handOff = _handOff;
    final redacted = await _redact(text);
    return mounted && handOff == _handOff ? redacted : null;
  }

  String get _fileName => 'verqis-${_source.name}.log';

  Future<void> _copy() async {
    final l10n = AppLocalizations.of(context);
    final text = await _redacted();
    if (text != null) await copyText(ref, l10n, text);
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final fileName = _fileName;
    final text = await _redacted();
    if (text == null) return;
    await saveTextAsFile(ref, l10n, fileName: fileName, text: text);
  }

  Future<void> _share() async {
    final fileName = _fileName;
    final text = await _redacted();
    if (text == null) return;
    await ref
        .read(fileExchangeProvider)
        .shareTextFile(fileName: fileName, text: text);
  }

  Future<void> _clear() async {
    final l10n = AppLocalizations.of(context);
    final source = _source;
    _handOff++;
    setState(() => _clearing = true);
    if (source == LogSource.app) {
      AppLogger.clearRecent();
    } else {
      final toasts = ref.read(toastQueueProvider.notifier);
      try {
        await ref.read(tunnelChannelProvider).clearLogs();
      } on AppFailure catch (failure) {
        if (failure case StorageFailure(
          reason: StorageFailureReason.writeFailed,
        )) {
          toasts.warning(l10n.loggingClearUnsaved);
        } else {
          toasts.failure(failure, l10n);
        }
      }
    }
    if (!mounted) return;
    await _read();
    if (mounted) setState(() => _clearing = false);
  }
}

/// The log as the screen shows it, kept so a search keystroke does not
/// redact it again.
final class _LogView {
  _LogView(this.text);

  final String text;
  late final List<String> lines = text.split('\n');
  late final List<String> lowered = [
    for (final line in lines) line.toLowerCase(),
  ];
}

/// The redactions running on another isolate, for a test that waits for them.
@visibleForTesting
int redactionsApart = 0;

/// About the size the screen redacts within a frame.
const int _redactApartFrom = 64 * 1024;

const AppLogger _logger = AppLogger('logging-screen');

/// Shown once the panel, which opens at the end, is scrolled back from it.
class _ToEnd extends StatelessWidget {
  const _ToEnd({required this.controller});

  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final away =
            controller.hasClients &&
            controller.offset > kMinInteractiveDimension;
        if (!away) return const SizedBox.shrink();
        return PanelAction(
          icon: AppIcons.moveDown,
          tooltip: l10n.loggingToEnd,
          onPressed: () {
            final motion = context.motion;
            if (motion.isInstant) {
              controller.jumpTo(0);
              return;
            }
            unawaited(
              controller.animateTo(
                0,
                duration: motion.screen,
                curve: motion.standard,
              ),
            );
          },
        );
      },
    );
  }
}

/// The least height the panel reads at, as a scrollable reports no height.
class _PanelFloor extends SingleChildRenderObjectWidget {
  const _PanelFloor({required super.child});

  static const double height = 240;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPanelFloor();
}

class _RenderPanelFloor extends RenderProxyBox {
  @override
  double computeMinIntrinsicHeight(double width) => _PanelFloor.height;

  @override
  double computeMaxIntrinsicHeight(double width) => _PanelFloor.height;
}
