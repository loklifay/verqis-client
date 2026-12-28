import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/shared/toast/app_toast.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/toast_overlay.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/accent_edge.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';

import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ProviderContainer container;

  setUp(() => container = ProviderContainer());

  tearDown(() => container.dispose());

  Future<void> pumpToast(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          // The close button's name comes from the localizations.
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: ToastOverlay(child: SizedBox.expand())),
        ),
      ),
    );
    container.read(toastQueueProvider.notifier).info('Saved');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('over one column the toast stands in the middle', (tester) async {
    await pumpToast(tester, const Size(400, 800));

    expect(tester.getCenter(find.byType(AppToast)).dx, closeTo(200, 1));
  });

  testWidgets('a toast is as tall as its text needs', (tester) async {
    await pumpToast(tester, const Size(400, 800));
    expect(
      tester.getSize(find.byType(AccentEdge)).height,
      kMinInteractiveDimension,
      reason: 'one line fits the close button',
    );

    container.read(toastQueueProvider.notifier).dismissAll();
    container
        .read(toastQueueProvider.notifier)
        .info('Saved', description: 'In the downloads folder');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.getSize(find.byType(AccentEdge).last).height,
      greaterThan(kMinInteractiveDimension),
    );
  });

  testWidgets(
    'the toasts below one that leaves move up without arriving again',
    (tester) async {
      await pumpToast(tester, const Size(400, 800));
      container.read(toastQueueProvider.notifier).info('Copied');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final top = tester.getTopLeft(find.byType(AccentEdge).first).dy;

      container
          .read(toastQueueProvider.notifier)
          .dismiss(container.read(toastQueueProvider).visible.first.id);
      await tester.pump();

      final below = find.ancestor(
        of: find.text('Copied'),
        matching: find.byType(FadeTransition),
      );
      expect(tester.widget<FadeTransition>(below.first).opacity.value, 1);
      expect(tester.getTopLeft(find.byType(AccentEdge)).dy, top);
    },
  );

  testWidgets('the gap under a toast closes with it', (tester) async {
    await pumpToast(tester, const Size(400, 800));
    container.read(toastQueueProvider.notifier).info('Copied');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final top = tester.getTopLeft(find.byType(AccentEdge).first).dy;

    await tester.tap(find.bySemanticsLabel('Close').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Saved'), findsNothing);
    expect(tester.getTopLeft(find.byType(AccentEdge)).dy, top);
  });

  testWidgets('a window with room for a sidebar puts it in the corner', (
    tester,
  ) async {
    await pumpToast(tester, const Size(1200, 800));

    expect(
      tester.getCenter(find.byType(AppToast)).dx,
      greaterThan(600),
      reason: 'it belongs beside the content it is about, not over it',
    );
  });

  group('the way back', () {
    late int undone;

    /// Under a screen of its own navigator, as the application stands.
    Future<void> pumpUndo(WidgetTester tester) async {
      undone = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(palette: AppColors.dark),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) =>
                ToastOverlay(child: child ?? const SizedBox.shrink()),
            home: Scaffold(
              body: Center(
                child: Column(
                  children: [
                    for (final label in ['One', 'Two'])
                      TextButton(
                        autofocus: label == 'One',
                        onPressed: () {},
                        child: Text(label),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      container
          .read(toastQueueProvider.notifier)
          .undoable('Rule deleted', undoLabel: 'Undo', onUndo: () => undone++);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    /// [time], and the frames a toast whose time ran out needs to be gone.
    Future<void> pass(WidgetTester tester, Duration time) async {
      await tester.pump(time);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
    }

    bool focusedInToast() {
      final context = FocusManager.instance.primaryFocus?.context;
      return context?.findAncestorWidgetOfExactType<AppToast>() != null;
    }

    Future<TestGesture> hoverToast(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('Rule deleted')));
      await tester.pump();
      return mouse;
    }

    testWidgets('waits while the focus is on it', (tester) async {
      await pumpUndo(tester);
      Focus.of(tester.element(find.byIcon(AppIcons.undo))).requestFocus();
      await tester.pump();
      expect(focusedInToast(), isTrue);

      await pass(tester, const Duration(seconds: 10));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(undone, 1);
      await tester.pumpAndSettle();
      expect(find.byType(AppToast), findsNothing);
    });

    testWidgets('is a press of F6 away, which also leads back', (tester) async {
      await pumpUndo(tester);
      final button = FocusManager.instance.primaryFocus;

      await tester.sendKeyEvent(LogicalKeyboardKey.f6);
      await tester.pump();
      expect(focusedInToast(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.f6);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, button);

      await tester.sendKeyEvent(LogicalKeyboardKey.f6);
      await pass(tester, const Duration(seconds: 10));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(undone, 1);
      expect(find.byType(AppToast), findsNothing);
      expect(FocusManager.instance.primaryFocus, button);
    });

    testWidgets('gives the focus back while another toast stays', (
      tester,
    ) async {
      await pumpUndo(tester);
      final button = FocusManager.instance.primaryFocus;
      container.read(toastQueueProvider.notifier).working('Moving');
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.f6);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await pass(tester, const Duration(milliseconds: 300));

      expect(find.byType(AppToast), findsOneWidget);
      expect(FocusManager.instance.primaryFocus, button);
    });

    testWidgets('a click under a pointer that stays does not start the clock', (
      tester,
    ) async {
      await pumpUndo(tester);
      final mouse = await hoverToast(tester);
      await mouse.down(tester.getCenter(find.text('Rule deleted')));
      await mouse.up();
      await tester.pump();
      await pass(tester, const Duration(seconds: 10));
      expect(find.byType(AppToast), findsOneWidget);

      await mouse.moveTo(Offset.zero);
      await tester.pump();
      await pass(tester, const Duration(seconds: 6));
      expect(
        find.byType(AppToast),
        findsOneWidget,
        reason: 'the rest of its time is kept',
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byType(AppToast), findsNothing);
    });

    testWidgets('is held while a screen reader stands on any part of it', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpUndo(tester);
      void reader(Finder part, SemanticsAction action) =>
          tester.binding.performSemanticsAction(
            SemanticsActionEvent(
              type: action,
              nodeId: tester.getSemantics(part).id,
              viewId: tester.view.viewId,
            ),
          );
      final text = find.text('Rule deleted');
      final undo = find.bySemanticsLabel('Undo');

      reader(text, SemanticsAction.didGainAccessibilityFocus);
      reader(undo, SemanticsAction.didGainAccessibilityFocus);
      reader(text, SemanticsAction.didLoseAccessibilityFocus);
      await tester.pump();
      await pass(tester, const Duration(seconds: 10));
      expect(find.byType(AppToast), findsOneWidget);

      reader(undo, SemanticsAction.didLoseAccessibilityFocus);
      await tester.pump();
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
      expect(find.byType(AppToast), findsNothing);
      semantics.dispose();
    });

    testWidgets('is taken once, however fast it is pressed', (tester) async {
      await pumpUndo(tester);
      final undo = find.byIcon(AppIcons.undo);
      await tester.tap(undo);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tap(undo);
      await tester.pumpAndSettle();

      expect(undone, 1);
    });
  });

  testWidgets('what a toast names is covered as the screens cover it', (
    tester,
  ) async {
    container.dispose();
    container = ProviderContainer(
      overrides: [
        privacyHidesProvider(PrivacyCategory.addresses).overrideWithValue(true),
      ],
    );
    await pumpToast(tester, const Size(400, 800));

    container
        .read(toastQueueProvider.notifier)
        .undoable(
          'Network removed',
          description: '192.168.7.0/24',
          descriptionPrivacy: PrivacyCategory.addresses,
          undoLabel: 'Undo',
          onUndo: () {},
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Network removed'), findsOneWidget);
    expect(find.text('192.168.7.0/24'), findsNothing);
    expect(find.text(PrivateText.dotsFor('192.168.7.0/24')), findsOneWidget);
  });

  testWidgets('a toast of success covers its description as well', (
    tester,
  ) async {
    container.dispose();
    container = ProviderContainer(
      overrides: [
        privacyHidesProvider(PrivacyCategory.names).overrideWithValue(true),
      ],
    );
    await pumpToast(tester, const Size(400, 800));

    container
        .read(toastQueueProvider.notifier)
        .success(
          'Server added',
          description: 'Home in Riga',
          descriptionPrivacy: PrivacyCategory.names,
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Server added'), findsOneWidget);
    expect(find.text('Home in Riga'), findsNothing);
    expect(find.text(PrivateText.dotsFor('Home in Riga')), findsOneWidget);
  });
}
