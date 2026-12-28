import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_section.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    TextDirection direction = TextDirection.ltr,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(palette: AppColors.dark),
      home: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(width: 400, child: child),
          ),
        ),
      ),
    ),
  );

  Widget group() => AppSection(
    label: 'Resolvers',
    action: AppButton(
      label: 'Measure',
      variant: AppButtonVariant.text,
      onPressed: () {},
    ),
    footnote: const Text('note'),
    child: const SizedBox(height: 80, child: Text('rows')),
  );

  testWidgets('the label starts the group and is a header', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, group());

    expect(
      tester.getTopLeft(find.byType(AppSection)).dy,
      tester.getTopLeft(find.text('Resolvers')).dy,
    );
    expect(
      tester.getSemantics(find.text('Resolvers')),
      matchesSemantics(label: 'Resolvers', isHeader: true),
    );
    expect(
      tester.getTopLeft(find.text('note')).dy,
      greaterThan(tester.getBottomLeft(find.text('rows')).dy),
    );
    handle.dispose();
  });

  testWidgets('an action leaves the label line as tall as it is without one', (
    tester,
  ) async {
    await pump(tester, group());
    final withAction = tester.getTopLeft(find.text('rows')).dy;

    await pump(
      tester,
      const AppSection(
        label: 'Resolvers',
        footnote: Text('note'),
        child: SizedBox(height: 80, child: Text('rows')),
      ),
    );

    expect(tester.getTopLeft(find.text('rows')).dy, withAction);
  });

  testWidgets('the action is a 48 dp target overhanging its line', (
    tester,
  ) async {
    var measured = 0;
    await pump(
      tester,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 24),
          AppSection(
            label: 'Resolvers',
            action: AppButton(
              label: 'Measure',
              variant: AppButtonVariant.text,
              onPressed: () => measured++,
            ),
            child: const SizedBox(height: 80, child: Text('rows')),
          ),
        ],
      ),
    );

    final target = tester.getRect(find.byType(AppButton));
    final label = tester.getRect(find.text('Resolvers'));
    expect(target.height, greaterThanOrEqualTo(kMinInteractiveDimension));
    expect(target.center.dy, closeTo(label.center.dy, 0.5));
    expect(target.top, lessThan(tester.getTopLeft(find.byType(AppSection)).dy));

    await tester.tapAt(Offset(target.center.dx, target.top + 2));
    expect(measured, 1, reason: 'the overhang above the section answers too');
  });

  testWidgets('the action stands at the end of the label line', (tester) async {
    await pump(tester, group());
    expect(
      tester.getCenter(find.text('Measure')).dx,
      greaterThan(tester.getCenter(find.text('Resolvers')).dx),
    );

    await pump(tester, group(), direction: TextDirection.rtl);
    expect(
      tester.getCenter(find.text('Measure')).dx,
      lessThan(tester.getCenter(find.text('Resolvers')).dx),
    );
  });

  testWidgets('a section header is the same label with the rhythm above', (
    tester,
  ) async {
    await pump(
      tester,
      const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSection(label: 'Group', child: SizedBox.shrink()),
          AppSectionHeader(title: 'Section'),
        ],
      ),
    );

    final group = tester.widget<Text>(find.text('Group'));
    final section = tester.widget<Text>(find.text('Section'));
    expect(section.style, group.style);
    expect(
      tester.getTopLeft(find.text('Section')).dx,
      tester.getTopLeft(find.text('Group')).dx,
    );
    expect(
      tester.getTopLeft(find.text('Section')).dy -
          tester.getBottomLeft(find.text('Group')).dy,
      greaterThanOrEqualTo(const AppSpacing().xl),
    );
  });
}
