import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/install/amnezia_dns_upstream.dart';
import '../../data/install/dns_configurator.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/dns_providers.dart';
import 'amnezia_dns_health.dart';
import 'amnezia_dns_image.dart';
import 'amnezia_dns_recursion.dart';
import 'refused_zones.dart';
import 'upstream_editor.dart';

/// The groups that ask the server, from one reading of it.
class AmneziaDnsOnServer extends ConsumerWidget {
  const AmneziaDnsOnServer({required this.serverId, super.key});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final reading = ref.watch(amneziaDnsReadingProvider(serverId));
    final checking = reading.isLoading;

    if (reading.error case final error?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppBanner(
            kind: AppMessageKind.warning,
            message: error is AppFailure
                ? error.localized(l10n)
                : l10n.dnsUpstreamUnread,
            action: AppButton(
              label: l10n.commonRetry,
              variant: AppButtonVariant.tonal,
              loading: checking,
              onPressed: checking
                  ? null
                  : () => ref.invalidate(amneziaDnsReadingProvider(serverId)),
            ),
          ),
          if (error is SshFailure) ...[
            SizedBox(height: spacing.sm),
            AppButton(
              label: l10n.screenServerAccess,
              variant: AppButtonVariant.text,
              expand: true,
              onPressed: () =>
                  context.push('${AppRoutes.serverAccess}?id=$serverId'),
            ),
          ],
        ],
      );
    }

    final value = reading.value;
    if (value == null) {
      return AppProgress(label: l10n.dnsUpstreamChecking);
    }
    final silent = switch (value.silentUpstream) {
      Success(value: final Set<UpstreamResolver> silent) => silent,
      _ => const <UpstreamResolver>{},
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (value.outdatedImage case Success(value: true)) ...[
          AmneziaDnsImage(serverId: serverId),
          SizedBox(height: spacing.lg),
        ],
        _Forwarding(
          serverId: serverId,
          forwarding: value.forwarding,
          silent: silent,
        ),
        SizedBox(height: spacing.lg),
        AmneziaDnsHealth(
          serverId: serverId,
          health: value.health,
          forwarding: value.forwarding,
          silent: silent,
          checking: checking || value.health == null,
        ),
        SizedBox(height: spacing.lg),
        RefusedZones(serverId: serverId, zones: value.refusedZones),
      ],
    );
  }
}

/// Recursion and the resolvers it replaces are one setting of the server: the
/// switch decides whether the list is asked at all.
class _Forwarding extends StatelessWidget {
  const _Forwarding({
    required this.serverId,
    required this.forwarding,
    required this.silent,
  });

  final String serverId;
  final Result<AmneziaDnsForwarding> forwarding;
  final Set<UpstreamResolver> silent;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final read = switch (forwarding) {
      Success(:final value) => value,
      Failure() => null,
    };
    final zone = read?.upstream;
    return AppSection(
      label: l10n.dnsUpstreamTitle,
      action: read == null || zone == null
          ? null
          : AmneziaDnsUpstreamEdit(
              serverId: serverId,
              zone: zone,
              file: read.file,
              ipv6: read.ipv6,
            ),
      footnote: AppHint(
        title: l10n.dnsRecursionHint,
        text: l10n.dnsRecursionMessage,
      ),
      child: switch (forwarding) {
        Failure(:final failure) => AppBanner(
          kind: AppMessageKind.warning,
          message: failure.localized(l10n),
        ),
        Success(:final value) => AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AmneziaDnsRecursion(
                serverId: serverId,
                recursive: value.recursive,
                file: value.file,
              ),
              if (zone != null)
                UpstreamResolverRows(resolvers: zone.resolvers, silent: silent),
            ],
          ),
        ),
      },
    );
  }
}
