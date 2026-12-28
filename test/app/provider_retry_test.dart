import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/app/provider_retry.dart';
import 'package:verqis_client/core/errors.dart';

/// How many times a provider failing with [error] is built over [period].
/// The container is disposed inside: a waiting retry is a pending timer.
Future<int> buildsOf(
  WidgetTester tester,
  Object error, {
  Duration period = const Duration(seconds: 30),
}) async {
  var builds = 0;
  final container = ProviderContainer(retry: appProviderRetry);
  final provider = FutureProvider<void>((ref) async {
    builds++;
    throw error;
  });
  final subscription = container.listen(provider, (_, _) {});

  await tester.pump(period);

  subscription.close();
  container.dispose();
  return builds;
}

void main() {
  testWidgets('a failure another machine answered is built once', (
    tester,
  ) async {
    final builds = await buildsOf(
      tester,
      const SshFailure(SshFailureReason.authentication),
    );

    expect(builds, 1);
  });

  testWidgets('a failure on this device is retried', (tester) async {
    final builds = await buildsOf(
      tester,
      const StorageFailure(StorageFailureReason.unreadable),
    );

    expect(builds, greaterThan(1));
  });

  testWidgets('anything else is retried the way Riverpod does', (tester) async {
    final builds = await buildsOf(tester, Exception('the disk was busy'));

    expect(builds, greaterThan(1));
  });
}
