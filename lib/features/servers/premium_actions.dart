import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/https_url.dart';
import '../../core/result.dart';
import '../../data/platform/link_opener.dart';
import '../../data/premium/premium_access.dart';
import '../../domain/server/premium_account.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/premium_servers.dart';
import '../../domain/server/subscription.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../../shared/widgets/search_field.dart';
import '../settings/experimental_confirm.dart';
import '../home/connection_providers.dart';
import 'premium_providers.dart';
import '../icons/chosen_icon_view.dart';
import '../icons/icon_picker.dart';
import '../share/share_result_view.dart';
import 'servers_providers.dart';
import '../../shared/widgets/app_modal.dart';

/// Asked once, before the first request to the gateway.
Future<bool> confirmPremiumRisk(BuildContext context, WidgetRef ref) =>
    confirmExperimental(context, ref, ExperimentalFeature.amneziaPremium);

/// The sheet only picks: the file is got under [context], which outlives it.
Future<void> showPremiumRouterFile(
  BuildContext context,
  WidgetRef ref,
  String groupId,
) async {
  final country = await showAppSheet<PremiumCountry>(
    context: context,
    title: AppLocalizations.of(context).premiumRouterFileGet,
    scrolls: false,
    builder: (context) => _CountriesSheet(groupId: groupId),
  );
  if (country == null || !context.mounted) return;
  await handOutPremiumAccess(context, ref, groupId, country);
}

/// Asks whom the access is for, with what it costs, then issues it.
Future<void> handOutPremiumAccess(
  BuildContext context,
  WidgetRef ref,
  String groupId,
  PremiumCountry country,
) async {
  final l10n = AppLocalizations.of(context);
  final whom = await showTextDialog(
    context,
    title: l10n.premiumRouterFileGet,
    subject: country.name,
    message: l10n.premiumRouterFileMessage,
    header: l10n.premiumAccessWhom,
    hint: l10n.premiumAccessWhomHint,
    icon: AppIcons.share,
  );
  if (whom == null || !context.mounted) return;
  await getPremiumRouterFile(
    context,
    ref,
    groupId,
    country,
    label: whom.isEmpty ? null : PremiumFileLabel(name: whom),
  );
}

Future<void> renamePremiumFile(
  BuildContext context,
  WidgetRef ref,
  String groupId,
  String country,
  PremiumFileLabel? label,
) async {
  final l10n = AppLocalizations.of(context);
  final whom = await showTextDialog(
    context,
    title: l10n.serverMenuRename,
    header: l10n.premiumAccessWhom,
    hint: l10n.premiumAccessWhomHint,
    current: label?.name,
  );
  if (whom == null) return;
  final icon = label?.icon;
  await _setLabel(
    ref,
    l10n,
    groupId,
    country,
    whom.isEmpty && icon == null
        ? null
        : PremiumFileLabel(name: whom, icon: icon),
  );
}

Future<void> showPremiumFileIconPicker(
  BuildContext context,
  WidgetRef ref,
  String groupId,
  String country,
  PremiumFileLabel? label,
) {
  final l10n = AppLocalizations.of(context);
  return showIconPicker(
    context: context,
    title: l10n.serverMenuIcon,
    selected: label?.icon,
    onPicked: (icon) => ref
        .read(premiumControllerProvider.notifier)
        .setFileLabel(
          groupId,
          country,
          PremiumFileLabel(name: label?.name ?? '', icon: icon),
        ),
  );
}

Future<void> _setLabel(
  WidgetRef ref,
  AppLocalizations l10n,
  String groupId,
  String country,
  PremiumFileLabel? label,
) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final written = await ref
      .read(premiumControllerProvider.notifier)
      .setFileLabel(groupId, country, label);
  if (written case Failure(:final failure)) toasts.failure(failure, l10n);
}

/// Every country of the subscription, alphabetical. Choosing one pops it for a
/// file.
class _CountriesSheet extends ConsumerStatefulWidget {
  const _CountriesSheet({required this.groupId});

  final String groupId;

  @override
  ConsumerState<_CountriesSheet> createState() => _CountriesSheetState();
}

class _CountriesSheetState extends ConsumerState<_CountriesSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final group = ref
        .watch(serversControllerProvider)
        .value
        ?.catalog
        .groupWithId(widget.groupId);
    final all = switch (group?.source) {
      PremiumSource(:final account?) =>
        [...account.countries]..sort(
          (left, right) =>
              left.name.toLowerCase().compareTo(right.name.toLowerCase()),
        ),
      _ => const <PremiumCountry>[],
    };
    if (all.isEmpty) {
      return Padding(
        padding: EdgeInsets.all(context.spacing.lg),
        child: Text(l10n.premiumNoCountries),
      );
    }
    final countries = searchPremiumCountries(all, _query);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: context.spacing.lg),
          child: Text(
            l10n.premiumRouterFileMessage,
            style: context.typography.label.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        ),
        SizedBox(height: context.spacing.sm),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: context.spacing.lg),
          child: SearchField(
            hint: l10n.premiumCountriesSearch,
            query: _query,
            onQuery: (value) => setState(() => _query = value),
          ),
        ),
        SizedBox(height: context.spacing.sm),
        if (countries.isEmpty)
          Padding(
            padding: EdgeInsets.all(context.spacing.lg),
            child: Text(l10n.commonNothingFound),
          ),
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: countries.length,
            itemBuilder: (context, index) {
              final country = countries[index];
              return AppListTile(
                title: country.name,
                leading: ChosenIconView(
                  icon: premiumIcon(country.code, country.flagCode),

                  size: AppIconSize.md,
                ),
                onTap: () => Navigator.of(context).pop(country),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Kept for the next connection, which issues it. A session running on the
/// subscription is raised again at once.
Future<void> setPremiumProtocol(
  WidgetRef ref,
  ServerGroup group,
  PremiumProtocol protocol,
) async {
  final saved = await ref
      .read(premiumControllerProvider.notifier)
      .setProtocol(group.id, protocol);
  if (saved is Failure) return;
  final connection = ref.read(connectionStateControllerProvider);
  final active = ref.read(activeServerProvider)?.id;
  if (connection.isDown || !group.serverIds.contains(active)) return;
  await ref.read(connectionStateControllerProvider.notifier).reconnect();
}

/// The access is shown once, to be handed over. It is not kept, and getting
/// it again issues another. [label] stays as the file's.
Future<void> getPremiumRouterFile(
  BuildContext context,
  WidgetRef ref,
  String groupId,
  PremiumCountry country, {
  PremiumFileLabel? label,
}) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final result = await ref
      .read(premiumControllerProvider.notifier)
      .routerFile(groupId, country.code, label: label);
  switch (result) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
    case Success(value: null):
      return;
    case Success(value: final String text):
      final whom = label?.name;
      switch (premiumAccess(
        text,
        country: country.name,
        whom: whom,
        icon: label?.icon,
      )) {
        case Failure(:final failure):
          toasts.failure(failure, l10n);
        case Success(:final value):
          if (!context.mounted) return;
          await showAppDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (context) => _AccessDialog(
              subject: whom == null || whom.isEmpty
                  ? country.name
                  : '${country.name} · $whom',
              access: value,
            ),
          );
      }
  }
}

/// Stays until closed, so a cancelled save can be done again without a new
/// issue.
class _AccessDialog extends StatefulWidget {
  const _AccessDialog({required this.subject, required this.access});

  final String subject;
  final PremiumAccess access;

  @override
  State<_AccessDialog> createState() => _AccessDialogState();
}

class _AccessDialogState extends State<_AccessDialog> {
  bool _file = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final access = widget.access;
    return AppDialog(
      icon: AppIcons.share,
      title: l10n.shareResultTitle,
      subject: widget.subject,
      message: l10n.premiumRouterFileReadyMessage,
      content: Flexible(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppSegmented<bool>(
                segments: [
                  AppSegment(value: false, label: l10n.premiumAccessAsKey),
                  AppSegment(value: true, label: l10n.premiumAccessAsFile),
                ],
                value: _file,
                onChanged: (file) => setState(() => _file = file),
              ),
              SizedBox(height: context.spacing.md),
              ShareResultView(
                key: ValueKey(_file),
                payload: _file ? access.file : access.key,
              ),
            ],
          ),
        ),
      ),
      answers: [
        AppAnswer.dismiss(
          label: l10n.commonClose,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

Future<void> revokePremiumRouterFile(
  BuildContext context,
  WidgetRef ref,
  String groupId,
  PremiumIssue file,
) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final result = await ref
      .read(premiumControllerProvider.notifier)
      .revokeRouterFile(groupId, file.code);
  if (result case Failure(:final failure)) toasts.failure(failure, l10n);
}

/// Reads the account again and says why it could not.
Future<void> refreshPremium(
  BuildContext context,
  WidgetRef ref,
  String groupId,
) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final result = await ref
      .read(premiumControllerProvider.notifier)
      .refresh(groupId);
  if (result case Failure(:final failure)) toasts.failure(failure, l10n);
}

Future<void> openPremiumRenewal(
  BuildContext context,
  WidgetRef ref,
  String groupId,
) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final open = ref.read(linkOpenerProvider);
  switch (await ref
      .read(premiumControllerProvider.notifier)
      .renewalLink(groupId)) {
    case Success(value: final link?):
      if (!await open(link)) toasts.warning(l10n.linkOpenFailed);
    case Success():
      break;
    case Failure(:final failure):
      toasts.failure(failure, l10n);
  }
}

/// Whether a tunnel runs on a server of [groupId]: giving back this device's
/// place would leave it standing on a dead peer.
bool carriesPremiumGroup(WidgetRef ref, String groupId) {
  final group = ref
      .read(serversControllerProvider)
      .value
      ?.catalog
      .groupWithId(groupId);
  final connection = ref.read(connectionStateControllerProvider.notifier);
  return group?.serverIds.any(connection.carries) ?? false;
}

/// Only `https`, `mailto` and a Telegram handle made an `https` link are
/// opened: the addresses come from the gateway.
Uri? premiumSupportLink(String value) {
  final trimmed = value.trim();
  if (trimmed.startsWith('@') && trimmed.length > 1) {
    return httpsUrl('https://t.me/${trimmed.substring(1)}');
  }
  if (RegExp(r'^[^@\s/:]+@[^@\s/:]+\.[^@\s/:]+$').hasMatch(trimmed)) {
    return Uri(scheme: 'mailto', path: trimmed);
  }
  return httpsUrl(trimmed);
}

Future<void> openPremiumSupport(WidgetRef ref, Uri link, String failed) async {
  if (!await ref.read(linkOpenerProvider)(link)) {
    ref.read(toastQueueProvider.notifier).warning(failed);
  }
}

Future<void> revokePremiumDevice(
  BuildContext context,
  WidgetRef ref,
  String groupId,
  PremiumIssue device,
) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final own =
      device.installation == ref.read(premiumInstallationProvider).value;
  final carried = own && carriesPremiumGroup(ref, groupId);
  if (carried) {
    await ref.read(connectionStateControllerProvider.notifier).standDown();
  }
  final result = await ref
      .read(premiumControllerProvider.notifier)
      .revokeDevice(groupId, device);
  if (result case Failure(:final failure)) toasts.failure(failure, l10n);
}

/// [device] removes only this device's server, otherwise the whole group.
Future<void> removePremium(
  BuildContext context,
  WidgetRef ref,
  ServerGroup group, {
  bool device = false,
}) async {
  final l10n = AppLocalizations.of(context);
  final carried = carriesPremiumGroup(ref, group.id);
  final revoke = await showAppDialog<bool>(
    context: context,
    builder: (context) => _RemoveDialog(whole: !device, carried: carried),
  );
  if (revoke == null || !context.mounted) return;
  if (carried) {
    await ref.read(connectionStateControllerProvider.notifier).standDown();
  }

  final controller = ref.read(premiumControllerProvider.notifier);
  final result = device
      ? await controller.removeServer(group.id, revoke: revoke)
      : await controller.removeGroup(group.id, revoke: revoke);
  if (result case Failure(:final failure)) {
    ref.read(toastQueueProvider.notifier).failure(failure, l10n);
  }
}

/// Pops whether the slot is to be given back, or null for no removal.
class _RemoveDialog extends StatefulWidget {
  const _RemoveDialog({required this.whole, required this.carried});

  final bool whole;

  /// A tunnel runs on the subscription and goes down with it.
  final bool carried;

  @override
  State<_RemoveDialog> createState() => _RemoveDialogState();
}

class _RemoveDialogState extends State<_RemoveDialog> {
  bool _revoke = true;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppDialog(
      icon: AppIcons.delete,
      danger: true,
      title: widget.whole
          ? l10n.premiumRemoveGroupTitle
          : l10n.premiumRemoveDeviceTitle,
      message: switch ((widget.whole, widget.carried)) {
        (true, true) =>
          '${l10n.premiumRemoveGroupMessage} ${l10n.premiumTunnelGoesDown}',
        (true, false) => l10n.premiumRemoveGroupMessage,
        (false, true) => l10n.premiumTunnelGoesDown,
        (false, false) => null,
      },
      content: AppCheckboxTile(
        title: l10n.premiumRevoke,
        value: _revoke,
        onChanged: (value) => setState(() => _revoke = value),
      ),
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(
          label: l10n.commonDelete,
          onPressed: () => Navigator.of(context).pop(_revoke),
        ),
      ],
    );
  }
}
