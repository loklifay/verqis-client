import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_choice.dart';
import '../servers/server_labels.dart';
import 'install_labels.dart';
import 'setup_providers.dart';

class SetupProtocolsScreen extends ConsumerStatefulWidget {
  const SetupProtocolsScreen({super.key});

  @override
  ConsumerState<SetupProtocolsScreen> createState() =>
      _SetupProtocolsScreenState();
}

class _SetupProtocolsScreenState extends ConsumerState<SetupProtocolsScreen> {
  bool _leaving = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final draft = ref.watch(setupControllerProvider);

    return AppScreen(
      title: l10n.screenSetupProtocols,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppCard(
            padding: EdgeInsets.zero,
            child: AppChoiceList<DockerContainer>(
              value: draft.container,
              onChanged: (container) => ref
                  .read(setupControllerProvider.notifier)
                  .chooseContainer(container),
              choices: [
                for (final container in installableContainers)
                  switch (draft.installTarget(container)) {
                    null => AppChoice<DockerContainer>(
                      value: container,
                      title: protocolName(container.protocol, l10n),
                      caption: l10n.setupProtocolInstalled,
                      enabled: false,
                    ),
                    DockerContainer.awgAlt => AppChoice<DockerContainer>(
                      value: DockerContainer.awgAlt,
                      title: protocolName(container.protocol, l10n),
                      caption: l10n.setupProtocolSecondEntrance,
                    ),
                    final DockerContainer target => AppChoice<DockerContainer>(
                      value: target,
                      title: protocolName(container.protocol, l10n),
                      caption: protocolPitch(container.protocol, l10n),
                    ),
                  },
              ],
            ),
          ),
          SizedBox(height: context.spacing.xl),
          AppButton(
            label: l10n.commonNext,
            expand: true,
            loading: _leaving,
            onPressed: _leaving || draft.installed.contains(draft.container)
                ? null
                : _next,
          ),
          if (draft.existingServerId == null) ...[
            SizedBox(height: context.spacing.sm),
            AppButton(
              label: l10n.setupProtocolsSkip,
              variant: AppButtonVariant.text,
              expand: true,
              onPressed: _leaving
                  ? null
                  : () => context.push(AppRoutes.setupAdding),
            ),
            AppHint(title: l10n.setupProtocolsSkipHint),
          ],
        ],
      ),
    );
  }

  Future<void> _next() async {
    final router = GoRouter.of(context);
    setState(() => _leaving = true);
    await ref
        .read(setupControllerProvider.notifier)
        .chooseContainer(ref.read(setupControllerProvider).container);
    await router.push(AppRoutes.setupProtocolSettings);
    if (mounted) setState(() => _leaving = false);
  }
}
