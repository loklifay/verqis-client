import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';
import 'package:verqis_client/shared/widgets/app_expandable_section.dart';

const String _title = 'Advanced';
const String _subtitle = 'Defaults';
const String _body = 'Workers';

class _Toggled extends StatefulWidget {
  const _Toggled({this.detached = false});

  final bool detached;

  @override
  State<_Toggled> createState() => _ToggledState();
}

class _ToggledState extends State<_Toggled> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => AppExpandableSection(
    id: 'advanced',
    icon: AppIcons.settings,
    title: _title,
    subtitle: _subtitle,
    expanded: _open,
    detached: widget.detached,
    onToggle: (_) => setState(() => _open = !_open),
    child: const Text(_body),
  );
}

void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool reduceMotion = false,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(palette: AppColors.dark),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(width: 360, child: child),
          ),
        ),
      ),
    ),
  );

  testWidgets('it unfolds its child in place and folds it again', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(tester, const _Toggled());

    expect(find.text(_body), findsNothing);
    expect(find.byIcon(AppIcons.expand), findsOneWidget);
    expect(
      tester.getSemantics(find.text(_title)),
      matchesSemantics(
        label: '$_title\n$_subtitle',
        isButton: true,
        hasExpandedState: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

    await tester.tap(find.text(_title));
    await tester.pumpAndSettle();
    expect(find.text(_body), findsOneWidget);
    expect(find.byIcon(AppIcons.collapse), findsOneWidget);
    expect(
      find.descendant(of: find.byType(AppCard), matching: find.text(_body)),
      findsOneWidget,
    );

    await tester.tap(find.text(_title));
    await tester.pumpAndSettle();
    expect(find.text(_body), findsNothing);
    handle.dispose();
  });

  testWidgets('a detached section unfolds under its card', (tester) async {
    await pump(tester, const _Toggled(detached: true));

    await tester.tap(find.text(_title));
    await tester.pumpAndSettle();
    expect(find.text(_body), findsOneWidget);
    expect(
      find.descendant(of: find.byType(AppCard), matching: find.text(_body)),
      findsNothing,
    );
  });

  testWidgets('it unfolds with animations off', (tester) async {
    await pump(tester, const _Toggled(), reduceMotion: true);

    await tester.tap(find.text(_title));
    await tester.pumpAndSettle();
    expect(find.text(_body), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
