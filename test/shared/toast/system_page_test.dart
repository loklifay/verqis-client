import 'dart:async';
import 'dart:typed_data';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/system_page.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final class _SystemChannel extends SystemChannelDefaults {
  /// Made on the first question, inside the test's own clock.
  late final Completer<LocalNetworkAnswer> answer = Completer();

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<LocalNetworkAnswer> requestLocalNetwork() => answer.future;
}

int _grantedReads = 0;

final _granted = Provider<int>((ref) => ++_grantedReads);

final class _Asker extends ConsumerStatefulWidget {
  const _Asker({required this.heard});

  final List<LocalNetworkAnswer?> heard;

  @override
  ConsumerState<_Asker> createState() => _AskerState();
}

final class _AskerState extends ConsumerState<_Asker> with SystemQuestion {
  @override
  Widget build(BuildContext context) {
    ref.watch(_granted);
    return TextButton(
      onPressed: () async => widget.heard.add(
        await askSystem(
          AppLocalizations.of(context),
          (system) => system.requestLocalNetwork(),
          granted: _granted,
        ),
      ),
      child: Text(asking ? 'Asking' : 'Ask'),
    );
  }
}

void main() {
  late _SystemChannel system;
  late ProviderContainer container;
  late List<LocalNetworkAnswer?> heard;

  setUp(() {
    _grantedReads = 0;
    system = _SystemChannel();
    container = ProviderContainer(
      overrides: [systemChannelProvider.overrideWithValue(system)],
    );
    heard = [];
  });

  tearDown(() => container.dispose());

  Future<void> pump(WidgetTester tester, {bool shown = true}) =>
      tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: shown ? _Asker(heard: heard) : const SizedBox.shrink(),
          ),
        ),
      );

  testWidgets('says it is asking until the system answers', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Ask'));
    await tester.pump();
    expect(find.text('Asking'), findsOneWidget);

    system.answer.complete(LocalNetworkAnswer.refused);
    await tester.pumpAndSettle();

    expect(find.text('Ask'), findsOneWidget);
    expect(heard, [LocalNetworkAnswer.refused]);
    expect(_grantedReads, 2);
  });

  testWidgets('a widget gone before the answer hears nothing', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Ask'));
    await tester.pump();

    await pump(tester, shown: false);
    system.answer.complete(LocalNetworkAnswer.granted);
    await tester.pumpAndSettle();

    expect(heard, [null]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failure is shown and answers nothing', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Ask'));
    await tester.pump();

    system.answer.completeError(
      const PlatformFailure(PlatformFailureReason.callFailed),
    );
    await tester.pumpAndSettle();

    expect(heard, [null]);
    expect(find.text('Ask'), findsOneWidget);
    expect(container.read(toastQueueProvider).visible, hasLength(1));
    expect(_grantedReads, 1);
  });
}
