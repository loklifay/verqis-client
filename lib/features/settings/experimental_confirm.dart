import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/settings/experimental_feature.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_dialog.dart';
import 'settings_providers.dart';
import '../../shared/icons/app_icons.dart';

export '../../domain/settings/experimental_feature.dart';

/// Whether [feature] may be turned on: true at once where its price was
/// accepted before, otherwise after the question is answered yes.
Future<bool> confirmExperimental(
  BuildContext context,
  WidgetRef ref,
  ExperimentalFeature feature,
) async {
  if (ref.read(experimentalAcceptanceControllerProvider).contains(feature)) {
    return true;
  }
  final l10n = AppLocalizations.of(context);
  final confirmed = await showAppConfirm(
    context: context,
    title: feature == ExperimentalFeature.amneziaPremium
        ? l10n.experimentalPremiumTitle
        : l10n.experimentalTitle,
    message: switch (feature) {
      ExperimentalFeature.dualPathAlways => l10n.experimentalDualPathMessage,
      ExperimentalFeature.dpiFakeStream => l10n.experimentalDpiFakeMessage,
      ExperimentalFeature.amneziaPremium => l10n.experimentalPremiumMessage,
    },
    icon: AppIcons.important,
    confirmLabel: feature == ExperimentalFeature.amneziaPremium
        ? l10n.experimentalPremiumConfirm
        : l10n.experimentalConfirm,
  );
  if (!confirmed || !context.mounted) return false;
  await ref
      .read(experimentalAcceptanceControllerProvider.notifier)
      .accept(feature);
  return true;
}
