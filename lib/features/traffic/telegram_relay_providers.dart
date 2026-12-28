import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/desktop/service_protocol.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/platform/host_capabilities.dart' as capabilities;
import '../../data/traffic/telegram_check.dart';
import '../../domain/traffic/telegram_relay.dart';
import 'telegram_community_providers.dart';

part 'telegram_relay_providers.g.dart';

/// Replaced in tests, which must not open connections.
@Riverpod(keepAlive: true)
TelegramCheck telegramCheck(Ref ref) => capabilities.hasDesktopService
    ? ServiceTelegramCheck(ref.watch(serviceClientProvider))
    : TelegramCheckChannel();

@immutable
sealed class TelegramCheckState {
  const TelegramCheckState();
}

final class TelegramCheckIdle extends TelegramCheckState {
  const TelegramCheckIdle();
}

final class TelegramCheckRunning extends TelegramCheckState {
  const TelegramCheckRunning();
}

final class TelegramCheckDone extends TelegramCheckState {
  const TelegramCheckDone(this.outcome);

  final TelegramCheckOutcome outcome;
}

final class TelegramCheckFailed extends TelegramCheckState {
  const TelegramCheckFailed(this.failure);

  final AppFailure failure;
}

/// Forgotten with the screen: an answer is about the network of the moment.
@riverpod
class TelegramCheckController extends _$TelegramCheckController {
  @override
  TelegramCheckState build() => const TelegramCheckIdle();

  Future<void> run() async {
    if (state is TelegramCheckRunning) return;
    state = const TelegramCheckRunning();
    final result = await ref
        .read(telegramCheckProvider)
        .check(ref.read(telegramEndpointsProvider));
    if (!ref.mounted) return;
    state = switch (result) {
      Success(:final value) => TelegramCheckDone(value),
      Failure(:final failure) => TelegramCheckFailed(failure),
    };
  }
}

/// Desktop: read again by the card on screen, since the port changes with no
/// request of the window's as the kill switch holds it or another program
/// takes it.
@Riverpod(keepAlive: true)
Future<TelegramRelayStatus> telegramRelayStatus(Ref ref) async =>
    decodeTelegramRelayStatus(
      await ref
          .watch(serviceClientProvider)
          .call(ServiceProtocol.methodTelegramRelayStatus),
    );
