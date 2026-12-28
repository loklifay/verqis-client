import 'dart:async';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/geo/geo_sets.dart';
import '../../data/geo/geo_store.dart';
import '../../data/geo/geo_table_format.dart';
import '../../data/traffic/profile_policy.dart';
import '../../data/traffic/route_estimate.dart';
import '../../data/traffic/rule_draft_preview.dart';
import '../../data/traffic/rule_translation.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/rule_draft.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../../domain/connection/live_answer.dart';
import '../home/live_wait_labels.dart';
import '../home/connection_providers.dart';
import '../home/live_reconfigure_providers.dart';
import '../servers/servers_providers.dart';
import '../settings/settings_profiles_providers.dart';
import '../settings/settings_providers.dart';
import 'control_labels.dart';
import 'recent_names_sheet.dart';
import 'rule_labels.dart';
import 'rule_list_providers.dart';
import 'rule_preview.dart';
import 'sites_providers.dart';
import 'traffic_providers.dart';

const AppLogger _logger = AppLogger('geo');

/// An edit and the settings it is meant for.
typedef RuleDraft = ({RuleEdit edit, SettingsTarget target});

typedef _DraftedPolicies = ({TrafficPolicy before, TrafficPolicy after});

/// An edit of many rules before it is stored: where the favorites go before
/// and after, what changes and what it costs in routes. Nothing is written
/// until it is applied, and then in one write.
class RuleDraftScreen extends ConsumerStatefulWidget {
  const RuleDraftScreen({required this.draft, super.key});

  final RuleDraft? draft;

  @override
  ConsumerState<RuleDraftScreen> createState() => _RuleDraftScreenState();
}

class _RuleDraftScreenState extends ConsumerState<RuleDraftScreen> {
  bool _refused = false;
  LiveWait? _waitsFor;

  /// The policy the edit is being stored over: from the write on, the screen
  /// shows that draft, not the edit applied twice.
  TrafficPolicy? _appliedOver;

  ({TrafficPolicy before, TrafficPolicy after})? _draft;
  ({String key, Future<Map<String, Set<String>>?> answer})? _lookup;

  /// Worked out again only when the policy changes: a large import costs as
  /// much as the rest of the frame.
  TrafficPolicy _afterOf(RuleEdit edit, TrafficPolicy before) {
    if (_draft case (before: final held, :final after)
        when identical(held, before)) {
      return after;
    }
    final after = edit.applyTo(before);
    _draft = (before: before, after: after);
    return after;
  }

  Future<Map<String, Set<String>>?> _countriesOf(
    GeoTablesStore store,
    Set<String> codes,
    List<String> addresses,
  ) {
    final key = '${(codes.toList()..sort()).join(',')}|${addresses.join(',')}';
    if (_lookup case (key: final held, :final answer) when held == key) {
      return answer;
    }
    final answer = _lookUp(store, codes, addresses);
    _lookup = (key: key, answer: answer);
    return answer;
  }

  static Future<Map<String, Set<String>>?> _lookUp(
    GeoTablesStore store,
    Set<String> codes,
    List<String> addresses,
  ) async {
    final table = await store.readGeoIp();
    if (table == null) return null;
    try {
      return await Isolate.run(() => geoIpCountriesOf(table, codes, addresses));
    } on GeoTableFormatException catch (error) {
      _logger.warning('The country table could not be read', error);
      return null;
    }
  }

  /// Offered to a live session first and stored once it takes it. With [live]
  /// off, or no session to ask, stored at once over the policy as it stands.
  Future<void> _apply(
    RuleDraft draft,
    TrafficPolicy before, {
    bool live = true,
  }) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final RuleDraft(:edit, :target) = draft;
    setState(() => _appliedOver = before);
    Result<void>? stored;
    Future<void> store() async =>
        stored = await controller.applyRuleEdit(edit, target: target);

    final answer = live ? await _offer(draft, store) : const OfferUnasked();
    if (answer is OfferUnasked) await store();
    if (!mounted) return;
    if (answer case OfferRefused(:final waitsFor)) {
      setState(() {
        _appliedOver = null;
        _refused = true;
        _waitsFor = waitsFor;
      });
      return;
    }
    if (stored case Failure(:final failure)) {
      setState(() => _appliedOver = null);
      toasts.failure(failure, l10n);
      return;
    }
    if (edit case RuleImport(:final rules)) {
      toasts.success(l10n.splitRulesImported(rules.length));
    }
    await Navigator.of(context).maybePop(true);
  }

  /// A draft no config can be built from is one the session cannot take, and
  /// one the store will refuse is left for it to say why.
  Future<LiveOffer> _offer(
    RuleDraft draft,
    Future<void> Function() store,
  ) async {
    final RuleDraft(:edit, :target) = draft;
    final standard = ref.read(trafficPolicyControllerProvider).value;
    final id = target.profileId;
    final intoDraft = id != null && ref.read(profileDraftProvider(id)) != null;
    if (standard == null || intoDraft) return const OfferUnasked();
    final unstored = switch (unstoredAfter(
      standard,
      ref
          .read(settingsProfilesControllerProvider)
          .value
          ?.byId(target.profileId),
      edit.applyTo,
    )) {
      Success(:final value) => value,
      Failure() => null,
    };
    if (unstored == null) return const OfferUnasked();
    final up =
        ref.read(connectionStateControllerProvider) ==
        ConnectionStatus.connected;
    return switch (ref.read(draftTunnelConfigProvider(unstored))) {
      Success(:final value) =>
        ref.read(liveReconfigureProvider.notifier).offer(value, store: store),
      Failure() when up => const OfferRefused(null),
      _ => const OfferUnasked(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final draft = widget.draft;
    final stored = draft == null
        ? null
        : ref.watch(targetTrafficPolicyProvider(draft.target));
    if (draft == null || stored == null) {
      return AppScreen(
        title: l10n.ruleDraftTitle,
        child: const Center(child: AppProgress()),
      );
    }

    final RuleDraft(:edit) = draft;
    final before = _appliedOver ?? stored;
    final after = _afterOf(edit, before);
    final favorites = stored.favorites;
    final codes = draftCountryCodes(before, after);
    final addresses = [
      for (final favorite in favorites)
        if (favoriteIsAddress(favorite)) favorite,
    ];
    final store = ref.watch(geoTablesStoreProvider);
    final lookup = codes.isEmpty || addresses.isEmpty
        ? null
        : _countriesOf(store, codes, addresses);

    final server = ref.watch(activeServerProvider);
    final onDesktop = ref.watch(onDesktopHostProvider);
    final routesNames = ref.watch(nameRoutingProvider);
    final geo = ref.watch(geoSetsProvider).value ?? GeoSets.empty;
    final bypassLocalNetwork = ref.watch(localNetworkControllerProvider);
    final lists = ref.watch(ruleListLookupProvider);
    RouteEstimate? estimate(TrafficPolicy policy) => server == null
        ? null
        : estimateRoutes(
            policy,
            protocol: server.defaultContainer?.container?.protocol,
            onDesktop: onDesktop,
            routesNames: routesNames,
            geo: geo,
            bypassLocalNetwork: bypassLocalNetwork,
          );
    final routesBefore = estimate(before);
    final routesAfter = estimate(after);

    return FutureBuilder<Map<String, Set<String>>?>(
      future: lookup,
      builder: (context, snapshot) {
        final pending =
            lookup != null && snapshot.connectionState != ConnectionState.done;
        final preview = previewRuleDraft(
          before: before,
          after: after,
          edit: edit,
          favorites: favorites,
          countries: lookup == null ? const {} : snapshot.data,
          lists: lists,
          resolverRulesAct: resolverRulesAct(
            protocol: server?.defaultContainer?.container?.protocol,
            routesNames: routesNames,
          ),
        );
        return AppScreen(
          title: l10n.ruleDraftTitle,
          bottom: _Answer(
            busy: _appliedOver != null,
            label: _refused ? l10n.ruleDraftSaveForReconnect : l10n.commonApply,
            onConfirm: () => unawaited(_apply(draft, before, live: !_refused)),
            onCancel: () => Navigator.of(context).maybePop(),
          ),
          slivers: [
            _DraftBody(
              summary: _summaryOf(edit, before, l10n),
              circumstances: ref.watch(ruleCircumstancesProvider),
              preview: preview,
              policies: (before: before, after: after),
              rulesOff: !after.rulesEnabled,
              refused: _refused,
              waitsFor: _waitsFor,
              editable: _appliedOver == null,
              pending: pending,
              full: favorites.length >= favoritesLimit,
              routes: (before: routesBefore, after: routesAfter),
            ),
          ],
        );
      },
    );
  }
}

String? _summaryOf(RuleEdit edit, TrafficPolicy before, AppLocalizations l10n) {
  String? nameOf(String id) => before.groupOf(id)?.name;
  return switch (edit) {
    RuleImport(:final rules, replace: true) => l10n.ruleDraftImportReplace(
      rules.length,
    ),
    RuleImport(:final rules) => l10n.ruleDraftImportAppend(rules.length),
    RuleRedirect(:final rules, :final direction) => l10n.ruleDraftRedirect(
      rules.length,
      ruleDirectionLabel(direction, l10n),
    ),
    GroupRemoval(:final groupId) => switch (nameOf(groupId)) {
      final name? => l10n.ruleDraftGroupRemove(name),
      null => null,
    },
  };
}

class _DraftBody extends StatelessWidget {
  const _DraftBody({
    required this.summary,
    required this.circumstances,
    required this.preview,
    required this.policies,
    required this.rulesOff,
    required this.refused,
    required this.waitsFor,
    required this.editable,
    required this.pending,
    required this.full,
    required this.routes,
  });

  /// Null where the category the edit names is already gone.
  final String? summary;
  final RuleCircumstances circumstances;
  final RuleDraftPreview preview;
  final _DraftedPolicies policies;
  final bool rulesOff;

  /// Stored, but not taken by the live session.
  final bool refused;
  final LiveWait? waitsFor;

  /// The favorites stay as they are while the draft is being stored.
  final bool editable;

  /// The country table is still being read for the favorite addresses.
  final bool pending;
  final bool full;
  final ({RouteEstimate? before, RouteEstimate? after}) routes;

  /// The earlier direction, and why the rule stops acting in the new one.
  String? _noteOf(TrafficRule rule, RuleDirection? was, AppLocalizations l10n) {
    if (was == null || was == rule.direction) return null;
    final idle = circumstances.unsupported(rule);
    final wasIdle = circumstances.unsupported(rule.copyWith(direction: was));
    return [
      l10n.providerRulesWas(ruleDirectionLabel(was, l10n)),
      if (idle != null && wasIdle == null) ruleUnsupportedLabel(idle, l10n),
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final padding = EdgeInsets.symmetric(horizontal: spacing.lg);
    final rowPadding = EdgeInsets.symmetric(vertical: spacing.xs);
    final diff = preview.diff;
    final changes = <({String title, List<TrafficRule> rules})>[
      (title: l10n.providerRulesAdded, rules: diff.added),
      (title: l10n.providerRulesRedirected, rules: diff.redirected),
      (title: l10n.providerRulesRemoved, rules: diff.removed),
    ];
    final (before: routesBefore, after: routesAfter) = routes;

    Widget box(Widget child, {double top = 0}) => SliverPadding(
      padding: padding + EdgeInsets.only(top: top),
      sliver: SliverToBoxAdapter(child: child),
    );

    return SliverMainAxisGroup(
      slivers: [
        box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (summary case final summary?) ...[
                PrivateText(
                  summary,
                  category: PrivacyCategory.rules,
                  style: context.typography.body,
                ),
                SizedBox(height: spacing.md),
              ],
              if (refused) ...[
                AppBanner(
                  kind: AppMessageKind.warning,
                  message: l10n.ruleDraftRefused,
                  detail: switch (waitsFor) {
                    final wait? => liveWaitLabel(wait, l10n),
                    null => null,
                  },
                ),
                SizedBox(height: spacing.sm),
              ],
              AppHint(title: l10n.ruleDraftPreliminary),
              if (rulesOff) AppHint(title: l10n.ruleDraftRulesOff),
            ],
          ),
        ),
        box(AppSectionHeader(title: l10n.ruleDraftFavorites)),
        if (pending)
          box(const Center(child: AppProgress()))
        else if (preview.favorites.isEmpty)
          box(_Muted(l10n.ruleDraftFavoritesEmpty))
        else
          SliverPadding(
            padding: padding,
            sliver: SliverList.builder(
              itemCount: preview.favorites.length,
              itemBuilder: (context, index) => _FavoriteRow(
                change: preview.favorites[index],
                policies: policies,
                removable: editable,
              ),
            ),
          ),
        if (editable) box(_FavoriteInput(full: full), top: spacing.sm),
        if ((routesBefore, routesAfter)
            case (final RouteEstimate was, final RouteEstimate will)
            when !was.isEmpty || !will.isEmpty)
          box(
            AppHint(
              title: l10n.ruleDraftRoutes(was.total, will.total),
              text: will.inverted ? l10n.splitRoutesInverted : null,
            ),
            top: spacing.lg,
          ),
        if (diff.isEmpty)
          box(_Muted(l10n.ruleDraftNothingChanges), top: spacing.lg),
        for (final section in changes)
          if (section.rules.isNotEmpty) ...[
            box(
              AppSectionHeader(
                title: '${section.title} · ${section.rules.length}',
              ),
            ),
            SliverPadding(
              padding: padding,
              sliver: SliverList.builder(
                itemCount: section.rules.length,
                itemBuilder: (context, index) {
                  final rule = section.rules[index];
                  return Padding(
                    padding: rowPadding,
                    child: RulePreview(
                      rule: rule,
                      note: _noteOf(rule, diff.previous[rule], l10n),
                    ),
                  );
                },
              ),
            ),
          ],
        if (preview.dormant.isNotEmpty) ...[
          box(
            AppSectionHeader(
              title: '${l10n.ruleDraftDormant} · ${preview.dormant.length}',
            ),
          ),
          SliverPadding(
            padding: padding,
            sliver: SliverList.builder(
              itemCount: preview.dormant.length,
              itemBuilder: (context, index) {
                final (:rule, :was) = preview.dormant[index];
                return Padding(
                  padding: rowPadding,
                  child: RulePreview(
                    rule: rule,
                    note: _noteOf(rule, was, l10n),
                  ),
                );
              },
            ),
          ),
        ],
        if (preview.overlaps.isNotEmpty) ...[
          box(
            AppSectionHeader(
              title: '${l10n.ruleDraftOverlaps} · ${preview.overlaps.length}',
            ),
          ),
          SliverPadding(
            padding: padding,
            sliver: SliverList.builder(
              itemCount: preview.overlaps.length,
              itemBuilder: (context, index) {
                final (:incoming, :existing) = preview.overlaps[index];
                return Padding(
                  padding: rowPadding,
                  child: RulePreview(
                    rule: incoming,
                    note: existing.enabled
                        ? l10n.ruleDraftOverlapKept(
                            ruleDirectionLabel(existing.direction, l10n),
                          )
                        : l10n.ruleDraftOverlapOff,
                  ),
                );
              },
            ),
          ),
        ],
        SliverToBoxAdapter(child: SizedBox(height: spacing.xl)),
      ],
    );
  }
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.typography.body.copyWith(color: context.colors.textMuted),
  );
}

class _FavoriteRow extends ConsumerWidget {
  const _FavoriteRow({
    required this.change,
    required this.policies,
    required this.removable,
  });

  final FavoriteChange change;
  final _DraftedPolicies policies;
  final bool removable;

  String _decision(
    FavoriteVerdict verdict,
    TrafficPolicy policy,
    AppLocalizations l10n,
    bool dpi,
  ) => ruleDecision(
    verdict.direction.withoutTheBypass(enabled: dpi),
    rule: verdict.rule,
    entry: verdict.entry,
    policy: policy,
    l10n: l10n,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final dpi = ref.watch(dpiBypassEnabledControllerProvider);
    final (:favorite, :before, :after) = change;
    final changed = !before.sameAs(after);
    final label = context.typography.label;
    final unchecked = switch (after.unchecked ?? before.unchecked) {
      DraftUnchecked.categories => l10n.ruleDraftCategoriesUnchecked,
      DraftUnchecked.country => l10n.ruleDraftCountryUnchecked,
      null => null,
    };

    return Padding(
      padding: EdgeInsets.symmetric(vertical: spacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                PrivateText(
                  favorite,
                  category: PrivacyCategory.rules,
                  style: context.typography.body,
                ),
                PrivateText(
                  l10n.ruleDraftBefore(
                    _decision(before, policies.before, l10n, dpi),
                  ),
                  category: PrivacyCategory.rules,
                  style: label.copyWith(color: colors.textMuted),
                ),
                PrivateText(
                  l10n.ruleDraftAfter(
                    _decision(after, policies.after, l10n, dpi),
                  ),
                  category: PrivacyCategory.rules,
                  style: label.copyWith(
                    color: changed ? colors.warning : colors.textMuted,
                  ),
                ),
                if (unchecked != null)
                  Text(
                    unchecked,
                    style: label.copyWith(color: colors.textMuted),
                  ),
              ],
            ),
          ),
          if (removable)
            AppIconButton(
              icon: AppIcons.delete,
              tooltip: l10n.ruleDraftFavoriteRemove,
              onPressed: () => unawaited(
                ref
                    .read(trafficPolicyControllerProvider.notifier)
                    .editFavorites(
                      (favorites) => [
                        for (final entry in favorites)
                          if (entry != favorite) entry,
                      ],
                    ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FavoriteInput extends ConsumerStatefulWidget {
  const _FavoriteInput({required this.full});

  final bool full;

  @override
  ConsumerState<_FavoriteInput> createState() => _FavoriteInputState();
}

class _FavoriteInputState extends ConsumerState<_FavoriteInput> {
  final TextEditingController _text = TextEditingController();
  bool _invalid = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final favorite = normalizeFavorite(_text.text);
    if (favorite == null) {
      setState(() => _invalid = true);
      return;
    }
    final stored = await ref
        .read(trafficPolicyControllerProvider.notifier)
        .editFavorites((favorites) => [...favorites, favorite]);
    if (!mounted) return;
    switch (stored) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success():
        _text.clear();
        setState(() => _invalid = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    if (widget.full) return _Muted(l10n.ruleDraftFavoritesFull(favoritesLimit));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AppTextField(
                controller: _text,
                hint: l10n.ruleDraftFavoriteHint,
                errorText: _invalid ? l10n.ruleDraftFavoriteInvalid : null,
                privacy: PrivacyCategory.rules,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                onChanged: (_) {
                  if (_invalid) setState(() => _invalid = false);
                },
                onSubmitted: (_) => unawaited(_add()),
              ),
            ),
            AppIconButton(
              icon: AppIcons.create,
              tooltip: l10n.commonAdd,
              onPressed: () => unawaited(_add()),
            ),
          ],
        ),
        if (ref.watch(classifyingSessionProvider))
          Padding(
            padding: EdgeInsets.only(top: spacing.sm),
            child: AppButton(
              label: l10n.ruleDraftFromRecent,
              variant: AppButtonVariant.tonal,
              onPressed: () => unawaited(showRecentFavoritesSheet(context)),
            ),
          ),
      ],
    );
  }
}

class _Answer extends StatelessWidget {
  const _Answer({
    required this.busy,
    required this.label,
    required this.onConfirm,
    required this.onCancel,
  });

  final bool busy;
  final String label;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Padding(
      padding: EdgeInsets.all(spacing.lg),
      child: Row(
        children: [
          Expanded(
            child: AppButton(
              label: l10n.commonCancel,
              variant: AppButtonVariant.tonal,
              expand: true,
              onPressed: busy ? null : onCancel,
            ),
          ),
          SizedBox(width: spacing.sm),
          Expanded(
            child: AppButton(
              label: label,
              expand: true,
              loading: busy,
              onPressed: busy ? null : onConfirm,
            ),
          ),
        ],
      ),
    );
  }
}
