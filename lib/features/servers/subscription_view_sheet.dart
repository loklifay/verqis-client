import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/tunnel/probe_result.dart';
import '../../domain/server/server.dart';
import '../../domain/server/subscription.dart';
import '../../domain/server/subscription_view.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../core/result.dart';
import 'liveness_providers.dart';
import '../icons/chosen_icon_view.dart';
import 'server_labels.dart';
import 'servers_providers.dart';
import 'subscription_providers.dart';

Future<void> showSubscriptionViewSheet(BuildContext context, String groupId) =>
    showAppSheet<void>(
      context: context,
      title: AppLocalizations.of(context).subscriptionView,
      builder: (context) => _ViewSheet(groupId: groupId),
    );

/// Every change is kept at once: the list behind the sheet follows it.
class _ViewSheet extends ConsumerWidget {
  const _ViewSheet({required this.groupId});

  final String groupId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final snapshot = ref.watch(serversControllerProvider).value;
    final group = snapshot?.catalog.groupWithId(groupId);
    final view = group?.view;
    if (snapshot == null || group == null || view == null) {
      return const SizedBox.shrink();
    }
    final members = snapshot.servers.withIds(group.serverIds);
    final protocols = {
      for (final server in members)
        protocolLabel(server.defaultContainer, l10n),
    }.toList()..sort();
    // Only the gateway names its countries, a provider's link gives codes.
    final countryNames = switch (group.source) {
      PremiumSource(:final account?) => account.namesByFlag,
      _ => const <String, String>{},
    };
    String countryTitle(String code) =>
        countryNames[code] ?? code.toUpperCase();
    final countries = {for (final server in members) ?server.country}.toList()
      ..sort(
        (left, right) => countryTitle(left).compareTo(countryTitle(right)),
      );
    final liveness = ref.watch(serverLivenessControllerProvider);
    final pings = [
      for (final server in members)
        if (liveness.displayOf(server.id) case ProbeAnswered(
          :final perExchange,
        ))
          perExchange.inMilliseconds,
    ]..sort();

    void save(SubscriptionView changed) =>
        unawaited(_save(context, ref, changed));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSection(
          label: l10n.subscriptionSort,
          child: AppChoiceList<SubscriptionSort>(
            flush: true,
            value: view.sort,
            onChanged: (sort) => save(view.copyWith(sort: sort)),
            choices: [
              AppChoice(
                value: SubscriptionSort.provider,
                title: l10n.subscriptionSortProvider,
              ),
              AppChoice(
                value: SubscriptionSort.ping,
                title: l10n.subscriptionSortPing,
              ),
              AppChoice(
                value: SubscriptionSort.name,
                title: l10n.subscriptionSortName,
              ),
              AppChoice(
                value: SubscriptionSort.country,
                title: l10n.subscriptionSortCountry,
              ),
              AppChoice(
                value: SubscriptionSort.region,
                title: l10n.subscriptionSortRegion,
              ),
            ],
          ),
        ),
        SizedBox(height: spacing.lg),
        AppSwitchTile(
          title: l10n.subscriptionHideSilent,
          subtitle: l10n.subscriptionHideSilentHint,
          value: view.hideSilent,
          flush: true,
          onChanged: (hide) => save(view.copyWith(hideSilent: hide)),
        ),
        SizedBox(height: spacing.lg),
        _PingRange(
          view: view,
          pings: pings,
          onChanged: (from, to) => save(view.withPingRange(from, to)),
        ),
        if (protocols.length > 1) ...[
          SizedBox(height: spacing.lg),
          _Choices(
            title: l10n.subscriptionProtocols,
            options: [
              for (final protocol in protocols)
                (value: protocol, title: protocol, leading: null),
            ],
            chosen: view.protocols,
            onChanged: (chosen) => save(view.copyWith(protocols: chosen)),
          ),
        ],
        if (countries.length > 1) ...[
          SizedBox(height: spacing.lg),
          _Choices(
            title: l10n.subscriptionCountries,
            options: [
              for (final country in countries)
                (
                  value: country,
                  title: countryTitle(country),
                  leading: FlagView(countryCode: country, size: 24),
                ),
            ],
            chosen: view.countries,
            onChanged: (chosen) => save(view.copyWith(countries: chosen)),
          ),
        ],
        SizedBox(height: spacing.lg),
        AppSection(
          label: l10n.subscriptionNameEmoji,
          child: AppChoiceList<NameEmoji>(
            flush: true,
            value: view.nameEmoji,
            onChanged: (emoji) => save(view.copyWith(nameEmoji: emoji)),
            choices: [
              AppChoice(
                value: NameEmoji.keep,
                title: l10n.subscriptionNameEmojiKeep,
              ),
              AppChoice(
                value: NameEmoji.flag,
                title: l10n.subscriptionNameEmojiFlag,
              ),
              AppChoice(
                value: NameEmoji.all,
                title: l10n.subscriptionNameEmojiAll,
              ),
            ],
          ),
        ),
        if (view != SubscriptionView.standard) ...[
          SizedBox(height: spacing.md),
          AppButton(
            label: l10n.subscriptionViewReset,
            variant: AppButtonVariant.tonal,
            expand: true,
            onPressed: () => save(SubscriptionView.standard),
          ),
        ],
      ],
    );
  }

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    SubscriptionView view,
  ) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final saved = await ref
        .read(subscriptionsControllerProvider.notifier)
        .setView(groupId, view);
    if (saved case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

/// Bounded by what was measured. Both ends at their limits is no range at all.
class _PingRange extends StatefulWidget {
  const _PingRange({
    required this.view,
    required this.pings,
    required this.onChanged,
  });

  final SubscriptionView view;

  /// The answers measured, in milliseconds, in order.
  final List<int> pings;
  final void Function(int? from, int? to) onChanged;

  @override
  State<_PingRange> createState() => _PingRangeState();
}

class _PingRangeState extends State<_PingRange> {
  /// The range while a thumb is dragged, null otherwise.
  RangeValues? _dragging;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pings = widget.pings;
    final view = widget.view;

    final Widget body;
    if (pings.length < 2 || pings.first == pings.last) {
      body = AppHint(title: l10n.subscriptionPingRangeUnmeasured);
    } else {
      final low = pings.first.toDouble();
      final high = pings.last.toDouble();
      final values =
          _dragging ??
          RangeValues(
            (view.pingFrom?.toDouble() ?? low).clamp(low, high),
            (view.pingTo?.toDouble() ?? high).clamp(low, high),
          );
      final any = values.start <= low && values.end >= high;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            any
                ? l10n.subscriptionPingRangeAny
                : l10n.subscriptionPingRangeValue(
                    values.start.round(),
                    values.end.round(),
                  ),
            style: context.typography.mono.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
          RangeSlider(
            values: values,
            min: low,
            max: high,
            onChanged: (chosen) => setState(() => _dragging = chosen),
            onChangeEnd: (chosen) {
              setState(() => _dragging = null);
              final from = chosen.start <= low ? null : chosen.start.round();
              final to = chosen.end >= high ? null : chosen.end.round();
              widget.onChanged(from, to);
            },
          ),
        ],
      );
    }
    return AppSection(label: l10n.subscriptionPingRange, child: body);
  }
}

typedef _Option = ({String value, String title, Widget? leading});

/// None chosen shows every one, so a choice narrows the list.
class _Choices extends StatelessWidget {
  const _Choices({
    required this.title,
    required this.options,
    required this.chosen,
    required this.onChanged,
  });

  final String title;
  final List<_Option> options;
  final Set<String> chosen;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) => AppSection(
    label: title,
    footnote: AppHint(
      title: AppLocalizations.of(context).subscriptionFilterAll,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final option in options)
          AppCheckboxTile(
            title: option.title,
            leading: option.leading,
            value: chosen.contains(option.value),
            flush: true,
            onChanged: (on) => onChanged(
              on
                  ? {...chosen, option.value}
                  : ({...chosen}..remove(option.value)),
            ),
          ),
      ],
    ),
  );
}
