import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/toast/app_toast.dart';
import 'package:verqis_client/shared/widgets/accent_edge.dart';
import 'package:verqis_client/shared/toast/toast_overlay.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const Duration _toastDuration = Duration(seconds: 5);

Widget _harness(ProviderContainer container) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp(
    theme: buildAppTheme(palette: AppColors.dark),
    // The close button's name comes from the localizations.
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: const Scaffold(body: SizedBox.expand()),
    builder: (context, child) =>
        ToastOverlay(child: child ?? const SizedBox.shrink()),
  ),
);

/// How much of the accent edge is still lit, which is the toast's time left.
double _timerValue(WidgetTester tester) {
  final edge = tester.widget<AccentEdge>(
    find
        .descendant(
          of: find.byType(AppToast).first,
          matching: find.byType(AccentEdge),
        )
        .first,
  );
  return edge.remaining?.value ?? 1;
}

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer();
  });

  tearDown(() => container.dispose());

  group('ToastQueue', () {
    testWidgets('three toasts are visible and the fourth waits in the queue', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(container));
      final queue = container.read(toastQueueProvider.notifier);

      for (final title in const ['first', 'second', 'third', 'fourth']) {
        queue.info(title, duration: _toastDuration);
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(AppToast), findsNWidgets(3));
      expect(find.text('fourth'), findsNothing);
      expect(container.read(toastQueueProvider).pending, hasLength(1));

      queue.dismiss(container.read(toastQueueProvider).visible.first.id);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('fourth'), findsOneWidget);
      expect(container.read(toastQueueProvider).pending, isEmpty);
    });

    testWidgets('a message about work under way outlives the clock', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(container));
      final queue = container.read(toastQueueProvider.notifier);

      final id = queue.working('saving');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('saving'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.pump(_toastDuration * 3);
      expect(find.text('saving'), findsOneWidget);

      queue.dismiss(id);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('saving'), findsNothing);
    });

    testWidgets('the countdown runs down and the toast leaves on its own', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(container));
      container
          .read(toastQueueProvider.notifier)
          .info('single', duration: _toastDuration);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final atStart = _timerValue(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(_timerValue(tester), lessThan(atStart));

      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(AppToast), findsNothing);
      expect(container.read(toastQueueProvider).visible, isEmpty);
    });

    testWidgets('the same message repeats in place instead of stacking', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(container));
      final toasts = container.read(toastQueueProvider.notifier);

      toasts.error('unreachable', duration: _toastDuration);
      await tester.pump();
      toasts.error('unreachable', duration: _toastDuration);
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(AppToast), findsOneWidget);
      expect(find.textContaining('×2'), findsOneWidget);
      expect(container.read(toastQueueProvider).visible.single.repeats, 2);

      // The clock starts over: the message has just been said again.
      expect(_timerValue(tester), greaterThan(0.9));
    });

    testWidgets('the toast clears the status bar once', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(500, 900);
      tester.view.padding = const FakeViewPadding(top: 48);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_harness(container));
      container
          .read(toastQueueProvider.notifier)
          .info('placed', duration: _toastDuration);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final top = tester.getTopLeft(find.byType(AppToast)).dy;
      expect(top, greaterThanOrEqualTo(48));
      expect(top, lessThan(96));
    });

    testWidgets('the cross is a control of its own beside the words', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_harness(container));
      container
          .read(toastQueueProvider.notifier)
          .info('Saved', duration: _toastDuration);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final SemanticsNode cross = tester.getSemantics(
        find.bySemanticsLabel('Close'),
      );
      expect(cross.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      expect(
        cross.label,
        'Close',
        reason: 'the cross took the message in with it',
      );
      expect(
        tester.getSemantics(find.text('Saved')).label,
        'Saved',
        reason: 'the words were said once as a label and once as text',
      );

      handle.dispose();
    });

    testWidgets('a toast swiped sideways leaves the queue', (tester) async {
      await tester.pumpWidget(_harness(container));
      container
          .read(toastQueueProvider.notifier)
          .info('swiped', duration: _toastDuration);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(AppToast), findsOneWidget);

      await tester.fling(find.byType(AppToast), const Offset(400, 0), 1000);
      // Short of the toast's own five seconds, so a swipe that did nothing fails.
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.byType(AppToast), findsNothing);
      expect(container.read(toastQueueProvider).visible, isEmpty);
    });

    testWidgets('a hovering mouse pauses the timer', (tester) async {
      await tester.pumpWidget(_harness(container));
      container
          .read(toastQueueProvider.notifier)
          .info('hovered', duration: _toastDuration);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(AppToast)));
      await tester.pump();

      final paused = _timerValue(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(_timerValue(tester), paused);

      await mouse.moveTo(Offset.zero);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_timerValue(tester), lessThan(paused));
    });

    testWidgets(
      'a deed undone from the toast carries its way back as an icon and '
      'stays longer',
      (tester) async {
        await tester.pumpWidget(_harness(container));
        var undone = 0;

        container
            .read(toastQueueProvider.notifier)
            .undoable('Deleted: 2', undoLabel: 'Undo', onUndo: () => undone++);
        await tester.pump();

        final message = container.read(toastQueueProvider).visible.single;
        expect(message.actionLabel, 'Undo');
        expect(message.duration, greaterThan(_toastDuration));
        await tester.pump(const AppMotion().toast);
        expect(find.text('Undo'), findsNothing);
        expect(find.byIcon(AppIcons.undo), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('Undo'));
        await tester.pump();
        expect(undone, 1);
        await tester.pumpAndSettle();
      },
    );
  });
}
