import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/failure_toast.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/message_kind.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ProviderContainer container;
  late AppLocalizations l10n;

  setUp(() async {
    container = ProviderContainer();
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  tearDown(() => container.dispose());

  ToastMessage shown(AppFailure failure) {
    container.read(toastQueueProvider.notifier).failure(failure, l10n);
    return container.read(toastQueueProvider).visible.last;
  }

  test('the world saying no is a warning', () {
    final message = shown(const SshFailure(SshFailureReason.authentication));

    expect(message.kind, AppMessageKind.warning);
    expect(message.title, l10n.failureSshAuthentication);
  });

  test('an assumption that did not hold is an error', () {
    final message = shown(
      const TunnelFailure(TunnelFailureReason.engineStopped),
    );

    expect(message.kind, AppMessageKind.error);
  });

  test('the two tones do not fold into one another', () {
    shown(const SshFailure(SshFailureReason.timeout));
    shown(const StorageFailure(StorageFailureReason.writeFailed));

    expect(container.read(toastQueueProvider).visible.map((one) => one.kind), [
      AppMessageKind.warning,
      AppMessageKind.error,
    ]);
  });
}
