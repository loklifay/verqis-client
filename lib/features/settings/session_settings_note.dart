import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/message_kind.dart';
import '../home/connection_providers.dart';
import '../servers/server_labels.dart';
import 'settings_profiles_providers.dart';

/// Whose settings the live session runs under where they are not those of the
/// server it stands on.
class SessionSettingsNote extends ConsumerWidget {
  const SessionSettingsNote({super.key, this.padding = EdgeInsets.zero});

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(foreignSettingsOwnerProvider);
    if (owner == null || ref.watch(connectionStateControllerProvider).isDown) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: padding,
      child: AppBanner(
        kind: AppMessageKind.info,
        message: AppLocalizations.of(context).sessionSettingsKept,
        detail: owner.name,
        detailPrivacy: ref.serverNamePrivacyOf(owner),
      ),
    );
  }
}
