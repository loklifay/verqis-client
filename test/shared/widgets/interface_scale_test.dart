import 'package:verqis_client/shared/widgets/interface_scale.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpScaled(
    WidgetTester tester, {
    required double scale,
    required Widget child,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, _) => InterfaceScale(scale: scale, child: child),
      ),
    );
  }

  testWidgets('the screens see a window as many times smaller', (tester) async {
    Size? seen;
    await pumpScaled(
      tester,
      scale: 1.5,
      child: Builder(
        builder: (context) {
          seen = MediaQuery.sizeOf(context);
          return const SizedBox.expand();
        },
      ),
    );

    expect(seen, const Size(800, 600));
  });

  testWidgets('a box is drawn and pressed where its scaled picture is', (
    tester,
  ) async {
    var pressed = 0;
    await pumpScaled(
      tester,
      scale: 2,
      child: Align(
        alignment: Alignment.topLeft,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => pressed++,
          child: const SizedBox(width: 100, height: 100),
        ),
      ),
    );

    expect(
      tester.getRect(find.byType(GestureDetector)),
      const Rect.fromLTWH(0, 0, 200, 200),
    );
    await tester.tapAt(const Offset(180, 180));
    expect(pressed, 1);
  });

  testWidgets('a new scale keeps the state below it', (tester) async {
    await pumpScaled(tester, scale: 1, child: const _Counter());
    await tester.tap(find.byType(_Counter));
    await tester.pump();

    await pumpScaled(tester, scale: 1.25, child: const _Counter());

    expect(find.text('1'), findsOneWidget);
  });
}

class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int _count = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => setState(() => _count++),
    child: Text('$_count', textDirection: TextDirection.ltr),
  );
}
