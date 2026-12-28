import 'dart:async';

import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/share/text_handoff.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ProviderContainer container;
  late TextEditingController field;
  late List<String> heard;

  setUp(() {
    container = ProviderContainer();
    field = TextEditingController(text: 'typed');
    heard = [];
  });

  tearDown(() {
    field.dispose();
    container.dispose();
  });

  void clipboardHolds(WidgetTester tester, Future<String?> Function() text) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? <String, Object?>{'text': await text()}
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }

  Future<(BuildContext, WidgetRef)> pump(WidgetTester tester) async {
    late (BuildContext, WidgetRef) screen;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Consumer(
            builder: (context, ref, _) {
              screen = (context, ref);
              return const Placeholder();
            },
          ),
        ),
      ),
    );
    return screen;
  }

  Future<void> paste((BuildContext, WidgetRef) screen) =>
      pasteInto(screen.$1, screen.$2, field, heard.add);

  testWidgets('the text goes in trimmed and is heard as typed', (tester) async {
    clipboardHolds(tester, () async => '  vpn://key \n');
    final screen = await pump(tester);

    await paste(screen);

    expect(field.text, 'vpn://key');
    expect(heard, ['vpn://key']);
  });

  testWidgets('an empty clipboard leaves the field and says so', (
    tester,
  ) async {
    clipboardHolds(tester, () async => '   ');
    final screen = await pump(tester);

    await paste(screen);

    expect(field.text, 'typed');
    expect(heard, isEmpty);
    expect(container.read(toastQueueProvider).visible, hasLength(1));
  });

  testWidgets('a screen gone while the clipboard answers is left alone', (
    tester,
  ) async {
    final answer = Completer<String?>();
    clipboardHolds(tester, () => answer.future);
    final screen = await pump(tester);

    final pasting = paste(screen);
    await tester.pumpWidget(const SizedBox.shrink());
    answer.complete('vpn://key');
    await pasting;

    expect(field.text, 'typed');
    expect(heard, isEmpty);
  });
}
