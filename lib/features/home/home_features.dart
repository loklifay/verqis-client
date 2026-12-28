import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/focus_ring.dart';
import '../settings/proxy_providers.dart';
import '../settings/setting_registry.dart';
import '../settings/settings_providers.dart';
import '../traffic/traffic_providers.dart';
import 'connection_providers.dart';

part 'home_features.g.dart';

enum HomeFeature {
  killSwitch(SettingLink.killSwitch, AppIcons.killSwitch),
  splitTunneling(SettingLink.splitTunneling, AppIcons.splitTunneling),
  dpiBypass(SettingLink.dpiBypass, AppIcons.dpiBypass),
  proxy(SettingLink.proxy, AppIcons.connection);

  const HomeFeature(this.link, this.icon);

  final SettingLink link;
  final IconData icon;
}

/// [on] is null where the system has not said.
typedef HomeFeatureState = ({HomeFeature feature, bool? on});

/// The features whose setting this platform offers, in a fixed order, so an
/// icon keeps its place whether it is on or not.
@riverpod
List<HomeFeatureState> homeFeatures(Ref ref) {
  final policy = ref.watch(activeTrafficPolicyProvider);
  // Android's kill switch is the system's, which the policy never holds.
  bool? on(HomeFeature feature) => switch (feature) {
    HomeFeature.killSwitch =>
      ref.watch(onDesktopHostProvider)
          ? policy.killSwitch != KillSwitchMode.off
          : ref.watch(systemAlwaysOnControllerProvider).lockdown,
    HomeFeature.splitTunneling =>
      policy.rulesEnabled ||
          policy.appListActs(onDesktop: ref.watch(onDesktopHostProvider)),
    HomeFeature.dpiBypass => ref.watch(dpiBypassEnabledControllerProvider),
    HomeFeature.proxy => ref.watch(activeProxyProfileProvider).enabled,
  };

  return [
    for (final feature in HomeFeature.values)
      if (settingOffered(feature.link, ref.watch))
        (feature: feature, on: on(feature)),
  ];
}

/// Under the ring, when the appearance setting asks for it.
class HomeFeatureRow extends ConsumerWidget {
  const HomeFeatureRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shown = ref.watch(homeFeaturesShownControllerProvider);
    final features = shown
        ? ref.watch(homeFeaturesProvider)
        : const <HomeFeatureState>[];

    return AppReveal(
      child: features.isEmpty
          ? null
          : Padding(
              padding: EdgeInsets.only(top: context.spacing.sm),
              child: Wrap(
                alignment: WrapAlignment.center,
                children: [
                  for (final state in features) _FeatureIcon(state: state),
                ],
              ),
            ),
    );
  }
}

class _FeatureIcon extends StatelessWidget {
  const _FeatureIcon({required this.state});

  final HomeFeatureState state;

  static const double _disc = 32;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final on = state.on ?? false;
    final label = l10n.homeFeatureState(
      _name(l10n, state.feature),
      switch (state.on) {
        true => l10n.commonOn,
        false => l10n.commonOff,
        null => l10n.killSwitchAndroidUnknown,
      },
    );

    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: FocusRing(
          circle: true,
          child: InkWell(
            onTap: () => GoRouter.of(context).openSetting(state.feature.link),
            customBorder: const CircleBorder(),
            child: SizedBox.square(
              dimension: kMinInteractiveDimension,
              child: Center(
                child: AnimatedContainer(
                  duration: context.motion.listItem,
                  width: _disc,
                  height: _disc,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: on
                        ? colors.accent.withValues(
                            alpha: AppColors.washShare * 2.5,
                          )
                        : null,
                    border: on
                        ? null
                        : Border.all(
                            color: colors.textMuted.withValues(alpha: 0.3),
                          ),
                  ),
                  child: Icon(
                    state.feature.icon,
                    size: AppIconSize.sm,
                    color: on
                        ? colors.accent
                        : colors.textMuted.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _name(AppLocalizations l10n, HomeFeature feature) => switch (feature) {
  HomeFeature.killSwitch => l10n.screenKillSwitch,
  HomeFeature.splitTunneling => l10n.screenSplitTunneling,
  HomeFeature.dpiBypass => l10n.screenDpiBypass,
  HomeFeature.proxy => l10n.screenProxy,
};
