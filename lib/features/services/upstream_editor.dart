import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/install/amnezia_dns_upstream.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_field.dart';
import '../settings/dns_providers.dart';

/// Changes what AmneziaDNS forwards to as a whole, in a sheet, so a new set
/// costs one restart.
class AmneziaDnsUpstreamEdit extends StatelessWidget {
  const AmneziaDnsUpstreamEdit({
    required this.serverId,
    required this.zone,
    required this.file,
    required this.ipv6,
    super.key,
  });

  final String serverId;
  final UpstreamZone zone;

  /// What [zone] was read from. A save replaces it only while it stands.
  final String file;

  /// Whether the resolver asks anything over IPv6.
  final bool ipv6;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppButton(
      label: l10n.dnsUpstreamEdit,
      icon: AppIcons.rename,
      variant: AppButtonVariant.text,
      onPressed: () => showAppSheet<void>(
        context: context,
        title: l10n.dnsUpstreamTitle,
        builder: (context) => UpstreamEditor(
          serverId: serverId,
          zone: zone,
          file: file,
          ipv6: ipv6,
        ),
      ),
    );
  }
}

class UpstreamResolverRows extends StatelessWidget {
  const UpstreamResolverRows({
    required this.resolvers,
    this.onDelete,
    this.silent = const {},
    super.key,
  });

  final List<UpstreamResolver> resolvers;

  /// The resolvers that did not answer the server asked alone.
  final Set<UpstreamResolver> silent;

  /// Null where the list is only shown. A single resolver offers none.
  final void Function(UpstreamResolver resolver)? onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final delete = onDelete;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final resolver in resolvers)
          AppListTile(
            title: resolver.address,
            monospace: true,
            subtitle: [
              '${resolver.port}',
              ?resolver.tlsName,
              if (silent.contains(resolver)) l10n.dnsUpstreamResolverSilent,
            ].join(' · '),
            trailing: delete == null
                ? null
                : AppIconButton(
                    icon: AppIcons.delete,
                    danger: true,
                    compact: true,
                    tooltip: l10n.commonDelete,
                    onPressed: resolvers.length > 1
                        ? () => delete(resolver)
                        : null,
                  ),
          ),
      ],
    );
  }
}

/// A draft of the whole set: nothing reaches the server before «Save».
class UpstreamEditor extends ConsumerStatefulWidget {
  const UpstreamEditor({
    required this.serverId,
    required this.zone,
    required this.file,
    required this.ipv6,
    super.key,
  });

  final String serverId;
  final UpstreamZone zone;
  final String file;
  final bool ipv6;

  @override
  ConsumerState<UpstreamEditor> createState() => _UpstreamEditorState();
}

class _UpstreamEditorState extends ConsumerState<UpstreamEditor> {
  final TextEditingController _address = TextEditingController();
  late final TextEditingController _port = TextEditingController(
    text: widget.zone.tls ? '853' : '53',
  );
  final TextEditingController _tlsName = TextEditingController();

  late List<UpstreamResolver> _draft = widget.zone.resolvers;
  String? _addressError;
  String? _portError;
  String? _tlsNameError;
  bool _busy = false;

  @override
  void dispose() {
    _address.dispose();
    _port.dispose();
    _tlsName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final unchanged = _sameAsRead;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppCard(
          padding: EdgeInsets.zero,
          child: UpstreamResolverRows(
            resolvers: _draft,
            onDelete: _busy
                ? null
                : (resolver) => setState(
                    () => _draft = [
                      for (final entry in _draft)
                        if (entry != resolver) entry,
                    ],
                  ),
          ),
        ),
        SizedBox(height: spacing.lg),
        AppTextField(
          controller: _address,
          header: l10n.dnsUpstreamAddress,
          hint: widget.ipv6
              ? l10n.dnsUpstreamAddressHint
              : l10n.dnsUpstreamAddressHintIpv4,
          errorText: _addressError,
          monospace: true,
          keyboardType: TextInputType.url,
          onChanged: (_) => setState(() => _addressError = null),
        ),
        SizedBox(height: spacing.md),
        AppTextField(
          controller: _port,
          header: l10n.dnsUpstreamPort,
          errorText: _portError,
          monospace: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (_) => setState(() => _portError = null),
        ),
        SizedBox(height: spacing.md),
        AppTextField(
          controller: _tlsName,
          header: l10n.dnsUpstreamTlsName,
          hint: 'dns.quad9.net',
          errorText: _tlsNameError,
          monospace: true,
          keyboardType: TextInputType.url,
          onChanged: (_) => setState(() => _tlsNameError = null),
          onSubmitted: (_) => _add(l10n),
        ),
        SizedBox(height: spacing.sm),
        AppButton(
          label: l10n.commonAdd,
          variant: AppButtonVariant.tonal,
          expand: true,
          onPressed: _busy ? null : () => _add(l10n),
        ),
        SizedBox(height: spacing.xl),
        AppButton(
          label: l10n.commonSave,
          expand: true,
          loading: _busy,
          onPressed: _busy || unchanged ? null : () => _save(l10n),
        ),
      ],
    );
  }

  bool get _sameAsRead {
    final read = widget.zone.resolvers;
    if (read.length != _draft.length) return false;
    for (var index = 0; index < read.length; index++) {
      if (read[index] != _draft[index]) return false;
    }
    return true;
  }

  /// A TLS zone needs the name: without it unbound takes any certificate.
  void _add(AppLocalizations l10n) {
    final input = upstreamResolverOf(_address.text, _port.text, _tlsName.text);
    switch (input) {
      case UpstreamRejected(:final field):
        setState(() {
          _addressError = field == UpstreamField.address
              ? l10n.dnsUpstreamAddressInvalid
              : null;
          _portError = field == UpstreamField.port
              ? l10n.dnsUpstreamPortInvalid
              : null;
          _tlsNameError = field == UpstreamField.tlsName
              ? l10n.dnsUpstreamTlsNameInvalid
              : null;
        });
      // unbound would never ask it, and the list would look as if it worked.
      case UpstreamAccepted(:final resolver)
          when !widget.ipv6 && resolver.address.contains(':'):
        setState(() => _addressError = l10n.dnsUpstreamIpv6Off);
      case UpstreamAccepted(:final resolver)
          when widget.zone.tls && resolver.tlsName == null:
        setState(() => _tlsNameError = l10n.dnsUpstreamTlsNameRequired);
      case UpstreamAccepted(:final resolver) when _draft.contains(resolver):
        setState(() => _addressError = l10n.dnsUpstreamDuplicate);
      case UpstreamAccepted(:final resolver):
        setState(() {
          _draft = [..._draft, resolver];
          _addressError = null;
          _portError = null;
          _tlsNameError = null;
        });
        _address.clear();
        _tlsName.clear();
    }
  }

  Future<void> _save(AppLocalizations l10n, {bool unchecked = false}) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    final result = await ref
        .read(dnsControllerProvider.notifier)
        .setAmneziaDnsUpstream(
          widget.serverId,
          _draft,
          replacing: widget.file,
          unchecked: unchecked,
        );
    if (!mounted) {
      switch (result) {
        case Success(:final value):
          if (value) toasts.success(l10n.dnsUpstreamApplied);
        case Failure(:final failure):
          toasts.failure(failure, l10n);
      }
      return;
    }
    setState(() => _busy = false);
    switch (result) {
      case Success(:final value):
        if (value) toasts.success(l10n.dnsUpstreamApplied);
        Navigator.of(context).pop();
      // A resolver can be down for now or reachable only after a port is opened, so the owner decides.
      case Failure(failure: final ServerFailure failure)
          when failure.reason ==
              ServerFailureReason.resolverUpstreamUnreachable:
        final anyway = await showAppConfirm(
          context: context,
          title: l10n.dnsUpstreamSilentTitle,
          message: l10n.dnsUpstreamSilentMessage,
          icon: AppIcons.dns,
          confirmLabel: l10n.dnsUpstreamSaveAnyway,
          danger: true,
        );
        if (anyway && mounted) await _save(l10n, unchecked: true);
      // The list under the draft is gone, the screen behind reads the new one.
      case Failure(failure: final ServerFailure failure)
          when failure.reason == ServerFailureReason.changedElsewhere:
        toasts.failure(failure, l10n);
        Navigator.of(context).pop();
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}
