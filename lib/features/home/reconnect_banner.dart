import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/message_kind.dart';
import 'connection_providers.dart';

class ReconnectBanner extends ConsumerStatefulWidget {
  const ReconnectBanner({required this.message, super.key});

  final String message;

  @override
  ConsumerState<ReconnectBanner> createState() => _ReconnectBannerState();
}

class _ReconnectBannerState extends ConsumerState<ReconnectBanner> {
  bool _reconnecting = false;

  @override
  Widget build(BuildContext context) => AppBanner(
    kind: AppMessageKind.warning,
    message: widget.message,
    action: AppButton(
      label: AppLocalizations.of(context).commonReconnect,
      loading: _reconnecting,
      onPressed: () => unawaited(_reconnect()),
    ),
  );

  Future<void> _reconnect() async {
    setState(() => _reconnecting = true);
    try {
      await ref.read(connectionStateControllerProvider.notifier).reconnect();
    } finally {
      if (mounted) setState(() => _reconnecting = false);
    }
  }
}
