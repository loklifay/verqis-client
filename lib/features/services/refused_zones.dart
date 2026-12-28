import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/install/dns_configurator.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/dns_providers.dart';

/// A setting of the server, not of this device: the list is read off the
/// container.
class RefusedZones extends ConsumerWidget {
  const RefusedZones({required this.serverId, required this.zones, super.key});

  final String serverId;
  final Result<RefusedZoneList> zones;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppSection(
      label: l10n.dnsRefusedTitle,
      footnote: AppHint(
        title: l10n.dnsRefusedMessage,
        text: l10n.dnsRefusedCaveat,
      ),
      child: switch (zones) {
        Failure(:final failure) => AppBanner(
          kind: AppMessageKind.warning,
          title: l10n.dnsRefusedUnreadTitle,
          message: failure.localized(l10n),
        ),
        Success(:final value) => _Editor(
          serverId: serverId,
          names: value.names,
          file: value.file,
        ),
      },
    );
  }
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor({
    required this.serverId,
    required this.names,
    required this.file,
  });

  final String serverId;
  final List<String> names;

  /// What [names] were read from, which the write is made over.
  final String file;

  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  final TextEditingController _name = TextEditingController();

  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final name in widget.names)
            AppListTile(
              title: _displayZone(name),
              subtitle: name == _displayZone(name) ? null : name,
              monospace: true,
              trailing: AppIconButton(
                icon: AppIcons.delete,
                danger: true,
                compact: true,
                tooltip: l10n.commonDelete,
                onPressed: _busy ? null : () => unawaited(_remove(name, l10n)),
              ),
            ),
          Padding(
            padding: EdgeInsets.all(spacing.lg),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: AppTextField(
                    controller: _name,
                    hint: l10n.dnsRefusedHint,
                    errorText: _error,
                    monospace: true,
                    onSubmitted: (_) => _add(l10n),
                  ),
                ),
                SizedBox(width: spacing.sm),
                AppButton(
                  label: l10n.commonAdd,
                  variant: AppButtonVariant.tonal,
                  loading: _busy,
                  onPressed: _busy ? null : () => _add(l10n),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _add(AppLocalizations l10n) async {
    final rule = parseRule(
      kind: RuleKind.zone,
      value: _name.text,
      direction: RuleDirection.block,
    );
    if (rule == null) {
      setState(() => _error = l10n.dnsRefusedInvalid);
      return;
    }
    if (widget.names.contains(rule.value)) {
      setState(() => _error = l10n.dnsRefusedDuplicate);
      return;
    }
    setState(() => _error = null);
    final scope = ProviderScope.containerOf(context, listen: false);
    setState(() => _busy = true);
    final written = await _write(scope, l10n, widget.serverId, [
      ...widget.names,
      rule.value,
    ], replacing: widget.file);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!written) return;
    scope.read(toastQueueProvider.notifier).success(l10n.dnsRefusedApplied);
    _name.clear();
  }

  /// Off the server at once. «Undo» writes the list back over the file this
  /// write leaves, like any other change to it.
  Future<void> _remove(String name, AppLocalizations l10n) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    final before = widget.names;
    final after = [
      for (final entry in before)
        if (entry != name) entry,
    ];
    setState(() => _busy = true);
    final written = await _write(
      scope,
      l10n,
      widget.serverId,
      after,
      replacing: widget.file,
    );
    if (mounted) setState(() => _busy = false);
    if (!written) return;
    final serverId = widget.serverId;
    scope
        .read(toastQueueProvider.notifier)
        .undoable(
          l10n.dnsRefusedRemoved,
          description: _displayZone(name),
          undoLabel: l10n.commonUndo,
          onUndo: () => unawaited(
            _write(
              scope,
              l10n,
              serverId,
              before,
              replacing: unboundZones(after),
            ),
          ),
        );
  }
}

/// Goes through the container, so an undo pressed after the screen is gone
/// still writes.
Future<bool> _write(
  ProviderContainer scope,
  AppLocalizations l10n,
  String serverId,
  List<String> names, {
  required String replacing,
}) async {
  final held = scope.listen(dnsControllerProvider, (_, _) {});
  try {
    final result = await scope
        .read(dnsControllerProvider.notifier)
        .applyRefusedZones(serverId, names, replacing: replacing);
    switch (result) {
      case Success():
        return true;
      case Failure(:final failure):
        scope.read(toastQueueProvider.notifier).failure(failure, l10n);
        return false;
    }
  } finally {
    held.close();
  }
}

String _displayZone(String name) => TrafficRule(
  kind: RuleKind.zone,
  value: name,
  direction: RuleDirection.block,
).displayValue;
