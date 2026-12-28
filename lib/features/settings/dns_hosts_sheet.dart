import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../core/text/punycode.dart';
import '../../data/traffic/hosts_records.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/private_text.dart';
import '../traffic/traffic_providers.dart';
import 'dns_records_providers.dart';
import 'privacy_providers.dart';

/// Own answers taken from the lines of a hosts file, shown before any is
/// stored.
Future<void> showHostsSheet(BuildContext context) => showAppSheet<void>(
  context: context,
  title: AppLocalizations.of(context).dnsHostsTitle,
  scrolls: false,
  builder: (context) => const _Hosts(),
);

class _Hosts extends ConsumerStatefulWidget {
  const _Hosts();

  @override
  ConsumerState<_Hosts> createState() => _HostsState();
}

class _HostsState extends ConsumerState<_Hosts> {
  final TextEditingController _text = TextEditingController();
  HostsReading? _reading;

  /// The names whose own answer the text replaces.
  final Set<String> _replaced = {};
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _read(String text) => setState(() {
    _replaced.clear();
    _reading = text.trim().isEmpty
        ? null
        : readHosts(
            text,
            existing:
                ref.read(editedTrafficPolicyProvider)?.dnsRecords ?? const [],
            application: ref.read(applicationNamesProvider),
          );
  });

  List<DnsRecord> _chosen(HostsReading reading) => [
    ...reading.added,
    for (final (existing: _, :replacement) in reading.taken)
      if (_replaced.contains(replacement.name)) replacement,
  ];

  Future<void> _save(HostsReading reading) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final records = _chosen(reading);
    setState(() => _saving = true);
    final stored = await ref
        .read(trafficPolicyControllerProvider.notifier)
        .saveDnsRecords(records);
    if (!mounted) return;
    switch (stored) {
      case Failure(:final failure):
        setState(() => _saving = false);
        toasts.failure(failure, l10n);
      case Success():
        toasts.success(l10n.dnsHostsSaved(records.length));
        Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final inset = EdgeInsets.symmetric(horizontal: spacing.lg);
    final reading = _reading;
    final chosen = reading == null ? 0 : _chosen(reading).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: inset,
          child: AppTextField(
            controller: _text,
            header: l10n.dnsHostsField,
            hint: '192.0.2.10 nas.example cloud.example',
            privacy: ref.watch(privacyHidesProvider(PrivacyCategory.addresses))
                ? PrivacyCategory.addresses
                : PrivacyCategory.rules,
            monospace: true,
            maxLines: 5,
            enabled: !_saving,
            onChanged: _read,
          ),
        ),
        SizedBox(height: spacing.sm),
        Padding(
          padding: inset,
          child: AppButton(
            label: l10n.commonPaste,
            icon: AppIcons.paste,
            variant: AppButtonVariant.tonal,
            expand: true,
            onPressed: _saving
                ? null
                : () => unawaited(pasteInto(context, ref, _text, _read)),
          ),
        ),
        if (reading != null) ...[
          SizedBox(height: spacing.md),
          Flexible(
            child: _Preview(
              reading: reading,
              replaced: _replaced,
              onReplace: _saving
                  ? null
                  : (name, {required replace}) => setState(
                      () => replace
                          ? _replaced.add(name)
                          : _replaced.remove(name),
                    ),
            ),
          ),
        ],
        SizedBox(height: spacing.md),
        Padding(
          padding: inset,
          child: AppButton(
            label: l10n.dnsHostsApply(chosen),
            expand: true,
            loading: _saving,
            onPressed: reading == null || chosen == 0 || _saving
                ? null
                : () => unawaited(_save(reading)),
          ),
        ),
      ],
    );
  }
}

class _Preview extends ConsumerWidget {
  const _Preview({
    required this.reading,
    required this.replaced,
    required this.onReplace,
  });

  static const int _named = 5;

  final HostsReading reading;
  final Set<String> replaced;
  final void Function(String name, {required bool replace})? onReplace;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final HostsReading(:added, :taken, :refused, :leftOut) = reading;
    String covered(String text) =>
        PrivateText.textOf(ref, text, PrivacyCategory.rules);
    String addresses(DnsRecord record) => PrivateText.textOf(
      ref,
      record.addresses.join(' · '),
      PrivacyCategory.addresses,
    );
    String named(List<String> names) => [
      for (final name in names.take(_named)) covered(toUnicodeDomain(name)),
      if (names.length > _named) l10n.profileDraftMore(names.length - _named),
    ].join(', ');
    final notes = [
      for (final MapEntry(key: reason, value: names) in refused.entries)
        switch (reason) {
          HostsRefusal.twoAddresses => l10n.dnsHostsTwoAddresses(named(names)),
          HostsRefusal.address => l10n.dnsHostsAddress(named(names)),
          HostsRefusal.name => l10n.dnsHostsName(named(names)),
        },
      if (leftOut > 0) l10n.dnsHostsOverLimit(leftOut, dnsRecordLimit),
      if (added.isEmpty && taken.isEmpty) l10n.dnsHostsNothing,
    ];

    return ListView.builder(
      shrinkWrap: true,
      itemCount: notes.length + taken.length + added.length,
      itemBuilder: (context, index) {
        if (index < notes.length) {
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.spacing.lg,
              vertical: context.spacing.xs,
            ),
            child: AppStatusLine(
              text: notes[index],
              tone: AppStatusTone.warning,
            ),
          );
        }
        final at = index - notes.length;
        if (at < taken.length) {
          final (:existing, :replacement) = taken[at];
          final name = replacement.name;
          final replace = onReplace;
          return AppCheckboxTile(
            title:
                '${covered(replacement.displayName)} · '
                '${addresses(replacement)}',
            subtitle: l10n.dnsHostsConflict(addresses(existing)),
            value: replaced.contains(name),
            onChanged: replace == null
                ? null
                : (checked) => replace(name, replace: checked),
          );
        }
        final record = added[at - taken.length];
        return AppListTile(
          title: record.displayName,
          titlePrivacy: PrivacyCategory.rules,
          subtitle: addresses(record),
        );
      },
    );
  }
}
