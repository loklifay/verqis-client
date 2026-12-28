import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/traffic/dpi_strategy_codec.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../settings/settings_providers.dart';
import 'dpi_engine_card.dart';
import 'dpi_handshake_view.dart';
import 'dpi_strategy_adoption.dart';
import 'dpi_strategy_return.dart';
import 'traffic_providers.dart';

part 'dpi_manual_screen.g.dart';

/// Every technique on its own, for somebody who knows which one the box in
/// front of them falls for. HTTP is left to the document: plain requests are
/// all but gone, and the ready sets still fill it.
class DpiManualScreen extends ConsumerStatefulWidget {
  const DpiManualScreen({super.key});

  @override
  ConsumerState<DpiManualScreen> createState() => _DpiManualScreenState();
}

class _DpiManualScreenState extends ConsumerState<DpiManualScreen> {
  static const String _segmentField = 'segment';
  static const String _hopsField = 'hops';
  static const String _delayField = 'delay';
  static const String _fakeHopsField = 'fakeHops';
  static const String _repeatsField = 'repeats';
  static const String _datagramHopsField = 'datagramHops';

  final TextEditingController _split = TextEditingController();
  final TextEditingController _records = TextEditingController();
  final TextEditingController _fakeName = TextEditingController();
  final TextEditingController _expert = TextEditingController();

  /// Kept across builds: a rebuilt controller moves the caret on every keystroke.
  final Map<String, TextEditingController> _numbers =
      <String, TextEditingController>{};

  /// The document as last laid into its field. What differs from it was typed
  /// and is not overwritten.
  String _laid = '';

  bool get _drafted => _expert.text != _laid;

  String? _splitError;
  String? _recordsError;
  String? _expertError;

  @override
  void initState() {
    super.initState();
    _fill(ref.read(dpiStrategyControllerProvider));
  }

  @override
  void dispose() {
    _split.dispose();
    _records.dispose();
    _fakeName.dispose();
    _expert.dispose();
    for (final number in _numbers.values) {
      number.dispose();
    }
    super.dispose();
  }

  /// Only for a strategy arriving from elsewhere than typing, so a field is not
  /// rewritten under the caret.
  void _fill(DpiStrategy strategy) {
    _split.text = strategy.tls.split.join(', ');
    _records.text = strategy.tls.records.join(', ');
    _fakeName.text = strategy.tls.fakeName;
    _layDocument(strategy);
    final numbers = _numbersOf(strategy);
    for (final entry in _numbers.entries) {
      entry.value.text = _numberText(numbers[entry.key] ?? 0);
    }
    _splitError = null;
    _recordsError = null;
  }

  void _layDocument(DpiStrategy strategy) {
    if (_drafted) return;
    _expert.text = _laid = _document(strategy);
    _expertError = null;
  }

  void _dropDraft() {
    _laid = _expert.text;
    _layDocument(ref.read(dpiStrategyControllerProvider));
    _tellDraft();
  }

  void _tellDraft() =>
      ref.read(dpiDocumentDraftedProvider.notifier).tell(drafted: _drafted);

  String _document(DpiStrategy strategy) => strategy.isEmpty
      ? ''
      : const JsonEncoder.withIndent('  ').convert(encodeDpiStrategy(strategy));

  void _write(DpiStrategy strategy) => unawaited(_store(strategy));

  Future<void> _store(DpiStrategy strategy) async {
    if (!await adoptDpiStrategy(context, ref, strategy) || !mounted) return;
    _layDocument(strategy);
  }

  /// Reads a list of positions, or names the first one that is not a position.
  ({List<String>? positions, String? error}) _positions(
    String text,
    AppLocalizations l10n,
  ) {
    final parts = [
      for (final part in text.split(','))
        if (part.trim().isNotEmpty) part.trim(),
    ];
    for (final part in parts) {
      if (dpiPositionProblem(part) != null) {
        return (positions: null, error: l10n.dpiPositionInvalid(part));
      }
    }
    return (positions: parts, error: null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final strategy = ref.watch(dpiStrategyControllerProvider);
    // Techniques only the Android router has are not offered on desktop.
    final desktop = ref.watch(onDesktopHostProvider);
    ref.listen(dpiStrategySwapControllerProvider, (_, swap) {
      if (swap != null) return;
      setState(() => _fill(ref.read(dpiStrategyControllerProvider)));
    });

    // Dropped on the way out, while a hidden tab may keep the screen.
    ref.listen(dpiDocumentDraftedProvider, (_, drafted) {
      if (!drafted && _drafted) setState(_dropDraft);
    });

    return AppScreen(
      title: l10n.dpiManualTitle,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          SettingAnchor(
            link: SettingLink.dpiBypassTls,
            child: AppSection(
              label: l10n.dpiSectionTls,
              footnote: _Notes(
                children: [
                  if (desktop)
                    AppHint(
                      title: l10n.dpiManualSomeIgnored,
                      text: dpiEngineHasDriver
                          ? l10n.dpiEngineIgnoredFields
                          : l10n.dpiEngineIgnoredFieldsLinux,
                    ),
                ],
              ),
              child: AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DpiHandshakeView(stream: strategy.tls),
                    SizedBox(height: spacing.lg),
                    _tlsFields(l10n, strategy, desktop: desktop),
                  ],
                ),
              ),
            ),
          ),
          SettingAnchor(
            link: SettingLink.dpiBypassDatagram,
            child: AppSection(
              label: l10n.dpiSectionDatagram,
              child: AppCard(
                child: _datagramFields(l10n, strategy, desktop: desktop),
              ),
            ),
          ),
          if (!desktop)
            SettingAnchor(
              link: SettingLink.dpiBypassMaxSegment,
              child: AppSection(
                label: l10n.dpiSectionSegment,
                footnote: AppHint(
                  title: l10n.dpiFieldMaxSegmentHint,
                  text: l10n.dpiFieldMaxSegmentHelper,
                ),
                child: AppCard(
                  child: _number(
                    key: _segmentField,
                    header: l10n.dpiFieldMaxSegment,
                    value: strategy.maxSegment,
                    onChanged: (value) =>
                        _write(strategy.copyWith(maxSegment: value)),
                  ),
                ),
              ),
            ),
          SettingAnchor(
            link: SettingLink.dpiBypassExpert,
            child: AppSection(
              label: l10n.dpiSectionExpert,
              footnote: AppHint(
                title: l10n.dpiExpertHint,
                text: l10n.dpiExpertHelper,
              ),
              child: AppCard(
                child: _expertFields(l10n, strategy, desktop: desktop),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tlsFields(
    AppLocalizations l10n,
    DpiStrategy strategy, {
    required bool desktop,
  }) {
    final spacing = context.spacing;
    final stream = strategy.tls;
    void change(DpiStream stream) => _write(strategy.copyWith(tls: stream));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingAnchor(
          link: SettingLink.dpiBypassTlsSplit,
          child: AppTextField(
            header: l10n.dpiFieldSplit,
            literal: true,
            helper: l10n.dpiFieldSplitHelper,
            hint: '1, midsld',
            controller: _split,
            errorText: _splitError,
            onChanged: (text) => setState(() {
              final read = _positions(text, l10n);
              _splitError = read.error;
              if (read.positions case final List<String> positions) {
                change(stream.copyWith(split: positions));
              }
            }),
          ),
        ),
        if (!desktop) ...[
          SizedBox(height: spacing.md),
          SettingAnchor(
            link: SettingLink.dpiBypassTlsRecords,
            child: AppTextField(
              header: l10n.dpiFieldRecords,
              literal: true,
              hint: 'midsld',
              controller: _records,
              errorText: _recordsError,
              onChanged: (text) => setState(() {
                final read = _positions(text, l10n);
                _recordsError = read.error;
                if (read.positions case final List<String> positions) {
                  change(stream.copyWith(records: positions));
                }
              }),
            ),
          ),
        ],
        SizedBox(height: spacing.sm),
        SettingAnchor(
          link: SettingLink.dpiBypassTlsDisorder,
          child: AppSwitchTile(
            title: l10n.dpiFieldDisorder,
            subtitle: l10n.dpiFieldDisorderNote,
            flush: true,
            value: stream.disorder,
            onChanged: (value) => change(stream.copyWith(disorder: value)),
          ),
        ),
        if (!desktop)
          SettingAnchor(
            link: SettingLink.dpiBypassTlsOutOfBand,
            child: AppSwitchTile(
              title: l10n.dpiFieldOutOfBand,
              subtitle: l10n.dpiFieldOutOfBandNote,
              flush: true,
              value: stream.outOfBand,
              onChanged: (value) => change(stream.copyWith(outOfBand: value)),
            ),
          ),
        SettingAnchor(
          link: SettingLink.dpiBypassTlsFake,
          child: AppSwitchTile(
            title: l10n.dpiFieldStreamFake,
            subtitle: l10n.dpiFieldStreamFakeNote,
            flush: true,
            value: stream.fake,
            onChanged: (value) => change(stream.copyWith(fake: value)),
          ),
        ),
        // A decoy stands in for the first piece, so a set naming no position is inert.
        if (!desktop && stream.fake && stream.split.isEmpty) ...[
          SizedBox(height: spacing.sm),
          AppBanner(
            kind: AppMessageKind.warning,
            message: l10n.dpiFakeNeedsSplit,
          ),
        ],
        if (stream.fake) ...[
          SizedBox(height: spacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _number(
                  key: _fakeHopsField,
                  header: l10n.dpiFieldFakeHops,
                  hint: l10n.dpiFieldHopsAuto,
                  helper: _autoHops(l10n, desktop: desktop),
                  value: stream.fakeHops,
                  onChanged: (value) =>
                      change(stream.copyWith(fakeHops: value)),
                ),
              ),
              SizedBox(width: spacing.md),
              Expanded(
                flex: 2,
                child: AppTextField(
                  header: l10n.dpiFieldFakeName,
                  literal: true,
                  helper: l10n.dpiFieldFakeNameHelper,
                  hint: whitelistedFakeName,
                  controller: _fakeName,
                  onChanged: (text) =>
                      change(stream.copyWith(fakeName: text.trim())),
                ),
              ),
            ],
          ),
        ],
        if (!desktop) ...[
          SizedBox(height: spacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _number(
                  key: _hopsField,
                  header: l10n.dpiFieldHops,
                  value: stream.hops,
                  onChanged: (value) => change(stream.copyWith(hops: value)),
                ),
              ),
              SizedBox(width: spacing.md),
              Expanded(
                child: _number(
                  key: _delayField,
                  header: l10n.dpiFieldDelay,
                  value: stream.delayMillis,
                  onChanged: (value) =>
                      change(stream.copyWith(delayMillis: value)),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _datagramFields(
    AppLocalizations l10n,
    DpiStrategy strategy, {
    required bool desktop,
  }) {
    final spacing = context.spacing;
    final fake = strategy.datagram;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingAnchor(
          link: SettingLink.dpiBypassDatagramFake,
          child: AppSwitchTile(
            title: l10n.dpiFieldFake,
            subtitle: l10n.dpiFieldFakeNote,
            flush: true,
            value: fake != null,
            onChanged: (value) => _write(
              value
                  ? strategy.copyWith(datagram: const DpiFake())
                  : strategy.copyWith(clearDatagram: true),
            ),
          ),
        ),
        if (fake != null) ...[
          SizedBox(height: spacing.md),
          AppSection(
            label: l10n.dpiFakePayload,
            child: AppChoiceTiles<String>(
              flush: true,
              choices: [
                AppChoice(
                  value: DpiFake.randomPayload,
                  title: l10n.dpiFakePayloadRandom,
                ),
                AppChoice(
                  value: DpiFake.zeroPayload,
                  title: l10n.dpiFakePayloadZero,
                ),
                if (!desktop)
                  AppChoice(
                    value: DpiFake.copyPayload,
                    title: l10n.dpiFakePayloadCopy,
                  ),
              ],
              value: fake.payload,
              onChanged: (payload) => _write(
                strategy.copyWith(datagram: fake.copyWith(payload: payload)),
              ),
            ),
          ),
          if (!desktop) ...[
            SizedBox(height: spacing.md),
            AppSection(
              label: l10n.dpiFakeOn,
              child: AppChoiceTiles<String>(
                flush: true,
                choices: [
                  AppChoice(
                    value: DpiFake.anyDatagram,
                    title: l10n.dpiFakeOnAny,
                  ),
                  AppChoice(
                    value: DpiFake.quicDatagram,
                    title: l10n.dpiFakeOnQuic,
                  ),
                  AppChoice(
                    value: DpiFake.stunDatagram,
                    title: l10n.dpiFakeOnStun,
                  ),
                ],
                value: fake.on,
                onChanged: (on) =>
                    _write(strategy.copyWith(datagram: fake.copyWith(on: on))),
              ),
            ),
          ],
          SizedBox(height: spacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _number(
                  key: _repeatsField,
                  header: l10n.dpiFieldRepeats,
                  value: fake.repeats,
                  onChanged: (value) => _write(
                    strategy.copyWith(datagram: fake.copyWith(repeats: value)),
                  ),
                ),
              ),
              SizedBox(width: spacing.md),
              Expanded(
                child: _number(
                  key: _datagramHopsField,
                  header: l10n.dpiFieldHops,
                  hint: l10n.dpiFieldHopsAuto,
                  helper: _autoHops(l10n, desktop: desktop),
                  value: fake.hops,
                  onChanged: (value) => _write(
                    strategy.copyWith(datagram: fake.copyWith(hops: value)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _expertFields(
    AppLocalizations l10n,
    DpiStrategy strategy, {
    required bool desktop,
  }) {
    final spacing = context.spacing;
    final stale = _drafted && _document(strategy) != _laid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppTextField(
          controller: _expert,
          errorText: _expertError,
          monospace: true,
          maxLines: 12,
          onChanged: (_) {
            setState(() => _expertError = null);
            _tellDraft();
          },
        ),
        if (stale) ...[
          SizedBox(height: spacing.md),
          AppBanner(
            kind: AppMessageKind.warning,
            message: l10n.dpiExpertDraftStale,
          ),
        ],
        SizedBox(height: spacing.md),
        AppEvenRow(
          children: [
            AppButton(
              label: l10n.dpiExpertApply,
              icon: AppIcons.check,
              variant: AppButtonVariant.tonal,
              onPressed: _drafted
                  ? () => unawaited(_applyDraft(stale: stale))
                  : null,
            ),
            if (_drafted)
              AppButton(
                label: l10n.commonCancel,
                icon: AppIcons.undo,
                variant: AppButtonVariant.text,
                onPressed: () => setState(_dropDraft),
              ),
          ],
        ),
        if (desktop) ...[
          SizedBox(height: spacing.md),
          const DpiEngineArgumentsField(),
          SizedBox(height: spacing.md),
          const DpiEnginePortsField(),
        ],
      ],
    );
  }

  /// [stale] where the fields moved on since the draft was begun.
  Future<void> _applyDraft({required bool stale}) async {
    final l10n = AppLocalizations.of(context);
    final (:strategy, :error) = _readDocument(l10n);
    setState(() => _expertError = error);
    if (strategy == null) return;
    if (stale) {
      final agreed = await showAppConfirm(
        context: context,
        title: l10n.dpiExpertReplaceTitle,
        message: l10n.dpiExpertDraftStale,
        confirmLabel: l10n.dpiExpertApply,
      );
      if (!agreed || !mounted) return;
    }
    await _adopt(strategy);
  }

  /// An unreadable document changes nothing: half-applying it would make the
  /// fields disagree with what is stored.
  ({DpiStrategy? strategy, String? error}) _readDocument(
    AppLocalizations l10n,
  ) {
    final text = _expert.text.trim();
    if (text.isEmpty) return (strategy: DpiStrategy.none, error: null);
    try {
      final document = jsonDecode(text);
      if (document is! Map<String, Object?>) {
        return (strategy: null, error: l10n.dpiExpertInvalid);
      }
      final strategy = decodeDpiStrategy(document);
      for (final position in [
        ...strategy.tls.split,
        ...strategy.tls.records,
        ...strategy.http.split,
        ...strategy.http.records,
      ]) {
        if (dpiPositionProblem(position) != null) {
          return (strategy: null, error: l10n.dpiPositionInvalid(position));
        }
      }
      return (strategy: strategy, error: null);
    } on FormatException {
      return (strategy: null, error: l10n.dpiExpertInvalid);
    }
  }

  /// The fields follow at once, what the session made of it is said later.
  Future<void> _adopt(DpiStrategy strategy) => applyDpiStrategy(
    context,
    ref,
    strategy,
    onStored: () => setState(() {
      _laid = _expert.text;
      _fill(strategy);
      _tellDraft();
    }),
  );

  Widget _number({
    required String key,
    required String header,
    required int value,
    required ValueChanged<int> onChanged,
    String? hint,
    String? helper,
  }) => AppTextField(
    header: header,
    hint: hint,
    helper: helper,
    controller: _numbers[key] ??= TextEditingController(
      text: _numberText(value),
    ),
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    onChanged: (text) => onChanged(int.tryParse(text) ?? 0),
  );

  /// An empty limit is the engine's own: zapret2 estimates it from the
  /// server's answer, the Android router has none to read.
  static String _autoHops(AppLocalizations l10n, {required bool desktop}) =>
      desktop ? l10n.dpiFieldHopsAutoDesktop : l10n.dpiFieldHopsAutoAndroid;

  static Map<String, int> _numbersOf(DpiStrategy strategy) => {
    _segmentField: strategy.maxSegment,
    _hopsField: strategy.tls.hops,
    _delayField: strategy.tls.delayMillis,
    _fakeHopsField: strategy.tls.fakeHops,
    _repeatsField: strategy.datagram?.repeats ?? 0,
    _datagramHopsField: strategy.datagram?.hops ?? 0,
  };

  static String _numberText(int value) => value == 0 ? '' : '$value';
}

/// Whether the document was typed over and not applied. It lives with the
/// screen.
@riverpod
class DpiDocumentDrafted extends _$DpiDocumentDrafted {
  @override
  bool build() => false;

  void tell({required bool drafted}) => state = drafted;
}

/// Whether the screen may go: a document typed and not applied goes with it.
/// Answers at once with no such document, so leaving takes no extra frame.
FutureOr<bool> confirmLeavingDpiDraft(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  return container.read(dpiDocumentDraftedProvider)
      ? _confirmLeaving(context, container)
      : true;
}

Future<bool> _confirmLeaving(
  BuildContext context,
  ProviderContainer container,
) async {
  final l10n = AppLocalizations.of(context);
  final leaves = await showAppConfirm(
    context: context,
    title: l10n.profileDraftDiscardTitle,
    message: l10n.dpiExpertLeaveMessage,
    confirmLabel: l10n.commonReset,
    danger: true,
  );
  if (leaves) {
    container.read(dpiDocumentDraftedProvider.notifier).tell(drafted: false);
  }
  return leaves;
}

class _Notes extends StatelessWidget {
  const _Notes({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}
