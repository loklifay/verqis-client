import 'dart:io';

import 'package:verqis_client/shared/widgets/text_measure.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const String _words = 'aaaa aaaa';

const TextStyle _style = TextStyle(fontSize: 10);

void main() {
  Future<T> measure<T>(
    WidgetTester tester,
    T Function(BuildContext context) question, {
    TextScaler scaler = TextScaler.noScaling,
  }) async {
    late T answer;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(textScaler: scaler),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: DefaultTextStyle(
            style: const TextStyle(),
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 100,
                child: Builder(
                  builder: (context) {
                    answer = question(context);
                    return const Text(_words, style: _style);
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return answer;
  }

  testWidgets('a line grows with the text scale', (tester) async {
    double line(BuildContext context) => lineHeightOf(context, _style);

    expect(await measure(tester, line), 10);
    expect(await measure(tester, line, scaler: const TextScaler.linear(2)), 20);
  });

  testWidgets('a font that arrives replaces what was measured without it', (
    tester,
  ) async {
    const family = 'TextMeasureArrival';
    const arriving = TextStyle(fontFamily: family, fontSize: 10);
    double line(BuildContext context) => lineHeightOf(context, arriving);

    final fallback = await measure(tester, line);

    final bytes = File('assets/fonts/InterVariable.ttf').readAsBytesSync();
    final loader = FontLoader(family)
      ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await tester.runAsync(loader.load);

    expect(await measure(tester, line), isNot(fallback));
  });

  testWidgets('a text exceeds its lines once it wraps past them', (
    tester,
  ) async {
    bool Function(BuildContext) exceeds(int lines) =>
        (context) => exceedsLines(
          context,
          _words,
          _style,
          maxLines: lines,
          maxWidth: 50,
        );

    expect(await measure(tester, exceeds(1)), isTrue);
    expect(await measure(tester, exceeds(2)), isFalse);
    expect(
      await measure(tester, exceeds(2), scaler: const TextScaler.linear(2)),
      isTrue,
    );
  });
}
