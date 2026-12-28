import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/geo/geo_providers.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/chain_order.dart';
import '../../domain/server/multihop.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_sheet.dart';
import 'chain_stay_card.dart';
import 'server_labels.dart';
import 'server_picker_sheet.dart';
import 'servers_providers.dart';

/// The containers of [server] a session can enter through another server.
List<ContainerConfig> clientEntryContainersOf(Server server) => [
  for (final container in server.tunnelContainers)
    if (_familyOf(container) != null && container.isConnectable) container,
];

/// The server a session of this one goes through first, chosen here for any
/// server, a subscription's included: neither machine is changed.
/// Several entrances fold under one row that sums them.
class ClientEntrySection extends StatefulWidget {
  const ClientEntrySection({required this.server, super.key});

  final Server server;

  @override
  State<ClientEntrySection> createState() => _ClientEntrySectionState();
}

class _ClientEntrySectionState extends State<ClientEntrySection> {
  bool _unfolded = false;

  @override
  Widget build(BuildContext context) {
    final server = widget.server;
    final containers = clientEntryContainersOf(server);
    if (containers.length < 2) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final container in containers)
            ..._tilesOf(server, container, grouped: false),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Summary(
          containers: containers,
          unfolded: _unfolded,
          onTap: () => setState(() => _unfolded = !_unfolded),
        ),
        AppReveal(
          child: _unfolded
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final container in containers)
                      ..._tilesOf(server, container, grouped: true),
                  ],
                )
              : null,
        ),
      ],
    );
  }
}

/// The servers of the chain in the order they are reached, then a place for one
/// more. The spare is offered only beside a first one: it takes over a chain and
/// never makes one.
List<Widget> _tilesOf(
  Server server,
  ContainerConfig container, {
  required bool grouped,
}) {
  final hops = container.hopsBefore.length;
  _EntryTile tile(int? hop) => _EntryTile(
    server: server,
    container: container,
    grouped: grouped,
    hop: hop,
  );
  return [
    tile(0),
    if (hops > 0) ...[
      for (var hop = 1; hop <= hops; hop++)
        if (hop < hops || hops + 1 < longestClientChain) tile(hop),
      tile(null),
      for (var hop = 0; hop < hops; hop++)
        _StayTile(server: server, container: container, hop: hop),
    ],
  ];
}

/// Where the entrances go, summed: direct, all through one server, or how
/// many of them go through another.
class _Summary extends ConsumerWidget {
  const _Summary({
    required this.containers,
    required this.unfolded,
    required this.onTap,
  });

  final List<ContainerConfig> containers;
  final bool unfolded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final servers = ref.watch(serversControllerProvider).value?.servers;
    final chained = [
      for (final container in containers)
        if (container.clientEntry case final entry?) entry.serverId,
    ];
    final names = {
      for (final id in chained)
        servers?.withId(id)?.name ?? l10n.clientEntryMissing,
    };
    final subtitle = switch (names.length) {
      0 => l10n.clientEntryDirect,
      1 when chained.length == containers.length => l10n.clientEntryThrough(
        names.single,
      ),
      _ =>
        '${l10n.clientEntryThrough(names.join(', '))} · '
            '${chained.length}/${containers.length}',
    };
    return Semantics(
      expanded: unfolded,
      child: AppListTile(
        icon: AppIcons.chainEntry,
        title: l10n.clientEntryTitle,
        subtitle: subtitle,
        subtitlePrivacy: chained.isEmpty ? null : PrivacyCategory.names,
        trailing: Icon(
          unfolded ? AppIcons.collapse : AppIcons.expand,
          size: AppIconSize.md,
          color: context.colors.textMuted,
        ),
        onTap: onTap,
      ),
    );
  }
}

class _EntryTile extends ConsumerWidget {
  const _EntryTile({
    required this.server,
    required this.container,
    required this.grouped,
    required this.hop,
  });

  final Server server;
  final ContainerConfig container;

  /// Under the summary row, a row is named by its entrance: the summary
  /// already says what the rows choose.
  final bool grouped;

  /// The place in [ContainerConfig.hopsBefore], one past its end where there is
  /// none yet. Null is the spare entry.
  final int? hop;

  ClientEntry? get _chosen => switch (hop) {
    null => container.spareEntry,
    final place => container.hopsBefore.elementAtOrNull(place),
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final servers = ref.watch(serversControllerProvider).value?.servers;
    final entry = servers?.withId(_chosen?.serverId);
    return AppListTile(
      icon: grouped ? null : AppIcons.chainEntry,
      title: switch (hop) {
        0 when grouped => entranceLabel(server, container, l10n),
        _ => _title(l10n),
      },
      subtitle: switch ((_chosen, entry)) {
        (null, _) => switch (hop) {
          null => l10n.clientEntrySpareNone,
          0 => l10n.clientEntryDirect,
          _ => l10n.clientHopNone,
        },
        (_, final Server entry) => l10n.clientEntryThrough(entry.name),
        (_, null) => l10n.clientEntryMissing,
      },
      subtitlePrivacy: entry == null ? null : PrivacyCategory.names,
      onTap: () => unawaited(_pick(context, ref)),
      trailing: _chosen == null
          ? null
          : AppGlyphButton(
              icon: AppIcons.close,
              color: context.colors.textMuted,
              tooltip: switch (hop) {
                null => l10n.clientEntrySpareNone,
                0 when container.middleHops.isEmpty => l10n.clientEntryDirect,
                _ => l10n.clientHopDrop,
              },
              onPressed: () => unawaited(_drop(context, ref)),
            ),
    );
  }

  String _title(AppLocalizations l10n) => switch (hop) {
    null => l10n.clientEntrySpareTitle,
    0 => l10n.clientEntryTitle,
    _ => l10n.clientHopTitle,
  };

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final chosen = _chosen;
    final picked = await pickServer(
      context,
      title: _title(l10n),
      selectedId: chosen?.serverId ?? '',
    );
    if (picked == null || !context.mounted) return;
    final hops = container.hopsBefore;
    if (picked != chosen?.serverId &&
        hops.any((other) => other.serverId == picked)) {
      toasts.warning(
        hop == null ? l10n.clientEntrySpareSame : l10n.clientHopSame,
      );
      return;
    }
    final servers = ref.read(serversControllerProvider).value?.servers;
    final candidate = servers?.withId(picked);
    final chaining = [
      if (candidate != null && candidate.id != server.id)
        for (final other in candidate.tunnelContainers)
          if (other.isConnectable && _familyOf(other) != null) other,
    ];
    if (chaining.isEmpty) {
      toasts.warning(l10n.clientEntryCannotChain);
      return;
    }

    final place = hop ?? 0;
    final families = [
      for (final other in hops)
        _familyOf(
          servers
              ?.withId(other.serverId)
              ?.tunnelContainerNamed(other.container),
        ),
      _familyOf(container),
    ];
    final next = families[chosen == null && hop != null ? place : place + 1];
    // Within one family the two hops share an engine and need no door.
    chaining.sort(
      (a, b) => (_familyOf(a) == next ? 0 : 1) - (_familyOf(b) == next ? 0 : 1),
    );
    final inserts = hop != null && chosen == null;
    List<ChainFamily?> chainWith(ContainerConfig other) => [
      ...families.take(place),
      _familyOf(other),
      ...families.skip(inserts ? place : place + 1),
    ];
    final fitting = [
      for (final other in chaining)
        if (!chainSplitsXray(chainWith(other))) other,
    ];
    if (fitting.isEmpty) {
      toasts.warning(l10n.failureConfigChainSplitsXray);
      return;
    }
    ClientEntry entryOf(ContainerConfig other) => ClientEntry(
      serverId: picked,
      container: other.containerName,
      stay: hop != null && picked == chosen?.serverId
          ? chosen?.stay ?? ChainStay.none
          : ChainStay.none,
    );
    // The server whose zones would have no way out with [other] in the chain.
    String? stuckWith(ContainerConfig other) {
      final before = chainWith(other)..removeLast();
      final entries = [
        ...hops.take(place),
        entryOf(other),
        ...hops.skip(inserts ? place : place + 1),
      ];
      for (final (index, each) in entries.indexed) {
        if (!each.stay.isEmpty &&
            !chainLetsOut(index, before, exit: _familyOf(container))) {
          return each.serverId;
        }
      }
      return null;
    }

    final entryContainer = fitting
        .where((other) => stuckWith(other) == null)
        .firstOrNull;
    if (entryContainer == null) {
      final stuck = servers?.withId(stuckWith(fitting.first));
      toasts.warning(
        l10n.failureConfigChainStay,
        description: stuck?.name,
        descriptionPrivacy: stuck == null
            ? null
            : serverNamePrivacy(
                stuck,
                group: ref
                    .read(serversControllerProvider)
                    .value
                    ?.catalog
                    .groupOf(stuck.id),
              ),
      );
      return;
    }
    final entry = entryOf(entryContainer);
    await _save(
      context,
      ref,
      hop == null
          ? container.copyWith(spareEntry: entry)
          : container.goingThrough([
              ...hops.take(place),
              entry,
              ...hops.skip(place + 1),
            ]),
    );
  }

  /// Taken back by the toast: the chain is a choice on this device alone.
  Future<void> _drop(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final previous = container;
    final hops = container.hopsBefore;
    final updated = switch (hop) {
      null => container.copyWith(clearSpareEntry: true),
      final place => container.goingThrough([
        ...hops.take(place),
        ...hops.skip(place + 1),
      ]),
    };
    if (!await _save(context, ref, updated)) return;
    toasts.undoable(
      switch (hop) {
        null => l10n.clientEntrySpareDropped,
        _ when updated.clientEntry == null => l10n.clientEntryDropped,
        _ => l10n.clientHopDropped,
      },
      undoLabel: l10n.commonUndo,
      onUndo: () => unawaited(_restore(ref, l10n, previous)),
    );
  }

  Future<void> _restore(
    WidgetRef ref,
    AppLocalizations l10n,
    ContainerConfig previous,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final servers = ref.read(serversControllerProvider.notifier);
    final stored = ref
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId(server.id);
    final current = stored?.tunnelContainerNamed(container.containerName);
    if (stored == null || current == null) return;
    final saved = await servers.replace(
      stored.withContainer(
        current
            .goingThrough(previous.hopsBefore)
            .copyWith(spareEntry: previous.spareEntry),
      ),
    );
    if (saved case Failure(:final failure)) toasts.failure(failure, l10n);
  }

  Future<bool> _save(
    BuildContext context,
    WidgetRef ref,
    ContainerConfig updated,
  ) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final saved = await ref
        .read(serversControllerProvider.notifier)
        .replace(server.withContainer(updated));
    if (saved case Failure(:final failure)) {
      toasts.failure(failure, l10n);
      return false;
    }
    return true;
  }
}

/// What leaves from one server of the chain itself. Not shown for a server that
/// cannot let it out: an XRay one of a WireGuard-family session, or one before it.
class _StayTile extends ConsumerWidget {
  const _StayTile({
    required this.server,
    required this.container,
    required this.hop,
  });

  final Server server;
  final ContainerConfig container;
  final int hop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final servers = ref.watch(serversControllerProvider).value?.servers;
    final families = [
      for (final other in container.hopsBefore)
        _familyOf(
          servers
              ?.withId(other.serverId)
              ?.tunnelContainerNamed(other.container),
        ),
    ];
    final entry = container.hopsBefore[hop];
    final holder = servers?.withId(entry.serverId);
    final lets = chainLetsOut(hop, families, exit: _familyOf(container));
    if (holder == null || (!lets && entry.stay.isEmpty)) {
      return const SizedBox.shrink();
    }
    final names = countryNamesOf(context, ref);
    return AppListTile(
      title: l10n.clientStayTitle(holder.name),
      titlePrivacy: PrivacyCategory.names,
      subtitle: entry.stay.isEmpty
          ? l10n.multihopStayNone
          : [
              for (final code in entry.stay.countries)
                names.nameOf(code) ?? code.toUpperCase(),
              ...entry.stay.subnets,
            ].join(', '),
      onTap: () => unawaited(
        showAppSheet<void>(
          context: context,
          title: l10n.multihopStayTitle,
          builder: (context) => _StaySheet(
            serverId: server.id,
            containerName: container.containerName,
            hop: hop,
            stay: entry.stay,
          ),
        ),
      ),
    );
  }
}

class _StaySheet extends ConsumerStatefulWidget {
  const _StaySheet({
    required this.serverId,
    required this.containerName,
    required this.hop,
    required this.stay,
  });

  final String serverId;
  final String containerName;
  final int hop;
  final ChainStay stay;

  @override
  ConsumerState<_StaySheet> createState() => _StaySheetState();
}

class _StaySheetState extends ConsumerState<_StaySheet> {
  late List<String> _countries = widget.stay.countries;
  late List<String> _subnets = widget.stay.subnets;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: context.spacing.md,
      children: [
        ChainStayCard(
          countries: _countries,
          subnets: _subnets,
          onCountries: _busy
              ? null
              : (value) => setState(() => _countries = value),
          onSubnets: _busy ? null : (value) => setState(() => _subnets = value),
        ),
        AppButton(
          label: l10n.commonSave,
          expand: true,
          loading: _busy,
          onPressed: _busy ? null : () => unawaited(_save(l10n)),
        ),
      ],
    );
  }

  Future<void> _save(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    final ChainStay stay;
    try {
      stay = await readChainStay(
        ref.read(geoTablesStoreProvider),
        widget.stay,
        countries: _countries,
        subnets: _subnets,
      );
    } on AppFailure catch (failure) {
      toasts.failure(failure, l10n);
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    final stored = ref
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId(widget.serverId);
    final container = stored?.tunnelContainerNamed(widget.containerName);
    if (stored == null ||
        container == null ||
        widget.hop >= container.hopsBefore.length) {
      Navigator.of(context).pop();
      return;
    }
    final saved = await ref
        .read(serversControllerProvider.notifier)
        .replace(
          stored.withContainer(
            container.goingThrough([
              for (final (index, hop) in container.hopsBefore.indexed)
                index == widget.hop ? hop.keeping(stay) : hop,
            ]),
          ),
        );
    if (saved case Failure(:final failure)) toasts.failure(failure, l10n);
    if (!mounted) return;
    Navigator.of(context).pop();
  }
}

ChainFamily? _familyOf(ContainerConfig? container) =>
    switch (container?.container?.protocol) {
      VpnProtocol.awg || VpnProtocol.wireGuard => ChainFamily.wireGuard,
      VpnProtocol.xray => ChainFamily.xray,
      _ => null,
    };
