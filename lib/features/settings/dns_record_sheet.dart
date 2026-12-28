import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_field.dart';
import '../traffic/rule_labels.dart';
import '../traffic/traffic_providers.dart';
import 'dns_records_providers.dart';
import 'privacy_providers.dart';

/// A null [record] writes a new one.
Future<void> showDnsRecordSheet(
  BuildContext context,
  WidgetRef ref, {
  DnsRecord? record,
}) async {
  final l10n = AppLocalizations.of(context);
  final written = await showAppSheet<DnsRecord>(
    context: context,
    title: record == null ? l10n.dnsRecordAdd : l10n.dnsRecordEdit,
    builder: (context) => _DnsRecordForm(record: record),
  );
  if (written == null || written == record || !context.mounted) return;

  final toasts = ref.read(toastQueueProvider.notifier);
  switch (await ref
      .read(trafficPolicyControllerProvider.notifier)
      .saveDnsRecord(written, replaced: record?.name)) {
    case Success():
      toasts.success(l10n.dnsRecordSaved);
    case Failure(:final failure):
      toasts.failure(failure, l10n);
  }
}

class _DnsRecordForm extends ConsumerStatefulWidget {
  const _DnsRecordForm({required this.record});

  final DnsRecord? record;

  @override
  ConsumerState<_DnsRecordForm> createState() => _DnsRecordFormState();
}

class _DnsRecordFormState extends ConsumerState<_DnsRecordForm> {
  late final TextEditingController _name = TextEditingController(
    text: widget.record?.displayName ?? '',
  );
  late final TextEditingController _ipv4 = TextEditingController(
    text: widget.record?.ipv4 ?? '',
  );
  late final TextEditingController _ipv6 = TextEditingController(
    text: widget.record?.ipv6 ?? '',
  );

  String? _nameError;
  String? _ipv4Error;
  String? _ipv6Error;

  @override
  void dispose() {
    _name.dispose();
    _ipv4.dispose();
    _ipv6.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppTextField(
          controller: _name,
          privacy: PrivacyCategory.rules,
          header: l10n.dnsRecordName,
          hint: ruleKindExample(RuleKind.domain, l10n),
          errorText: _nameError,
          monospace: true,
          autofocus: widget.record == null,
          onChanged: (_) => setState(() => _nameError = null),
        ),
        SizedBox(height: spacing.lg),
        AppTextField(
          controller: _ipv4,
          privacy: PrivacyCategory.addresses,
          header: 'IPv4',
          hint: l10n.dnsRecordEmptyHint('A'),
          errorText: _ipv4Error,
          monospace: true,
          onChanged: (_) => _clearAddressErrors(),
        ),
        SizedBox(height: spacing.lg),
        AppTextField(
          controller: _ipv6,
          privacy: PrivacyCategory.addresses,
          header: 'IPv6',
          hint: l10n.dnsRecordEmptyHint('AAAA'),
          errorText: _ipv6Error,
          monospace: true,
          onChanged: (_) => _clearAddressErrors(),
          onSubmitted: (_) => _submit(l10n),
        ),
        SizedBox(height: spacing.xl),
        AppButton(
          label: widget.record == null ? l10n.commonAdd : l10n.commonSave,
          expand: true,
          onPressed: () => _submit(l10n),
        ),
      ],
    );
  }

  void _clearAddressErrors() => setState(() {
    _ipv4Error = null;
    _ipv6Error = null;
  });

  /// Every field is judged on its own, so the sheet names each one wrong.
  void _submit(AppLocalizations l10n) {
    final name = normalizeRuleValue(RuleKind.domain, _name.text);
    final typedIpv4 = _ipv4.text.trim();
    final typedIpv6 = _ipv6.text.trim();
    final ipv4 = dnsRecordAddress(typedIpv4, InternetAddressType.IPv4);
    final ipv6 = dnsRecordAddress(typedIpv6, InternetAddressType.IPv6);
    final nameError = _nameErrorOf(name, l10n);
    final ipv4Error = typedIpv4.isEmpty && typedIpv6.isEmpty
        ? l10n.dnsRecordNeedsAddress
        : typedIpv4.isNotEmpty && ipv4 == null
        ? l10n.dnsRecordInvalidAddress('IPv4')
        : null;
    final ipv6Error = typedIpv6.isNotEmpty && ipv6 == null
        ? l10n.dnsRecordInvalidAddress('IPv6')
        : null;
    if (name == null ||
        nameError != null ||
        ipv4Error != null ||
        ipv6Error != null) {
      setState(() {
        _nameError = nameError;
        _ipv4Error = ipv4Error;
        _ipv6Error = ipv6Error;
      });
      return;
    }
    Navigator.of(context).pop(
      DnsRecord(
        name: name,
        ipv4: ipv4,
        ipv6: ipv6,
        enabled: widget.record?.enabled ?? true,
      ),
    );
  }

  String? _nameErrorOf(String? name, AppLocalizations l10n) {
    if (name == null) return l10n.dnsRefusedInvalid;
    final own = widget.record?.name == name;
    final refusal = dnsRecordNameRefusal(
      name,
      application: own ? const {} : ref.read(applicationNamesProvider),
    );
    if (refusal != null) {
      return switch (refusal) {
        DnsRecordNameRefusal.mdns => l10n.dnsResolverRuleLocalMdns,
        DnsRecordNameRefusal.reserved => l10n.dnsRecordReserved,
        DnsRecordNameRefusal.short => l10n.dnsRecordShort,
        DnsRecordNameRefusal.application => l10n.dnsRecordApplication,
      };
    }
    final records =
        ref.read(editedTrafficPolicyProvider)?.dnsRecords ?? const [];
    return !own && records.any((record) => record.name == name)
        ? l10n.dnsRecordDuplicate
        : null;
  }
}
