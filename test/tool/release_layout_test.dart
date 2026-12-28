import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/release_layout.dart';

void main() {
  late Directory output;
  late ReleaseLayout layout;

  setUp(() {
    output = Directory.systemTemp.createTempSync('release_layout');
    layout = ReleaseLayout(output, ['android', 'windows']);
  });

  tearDown(() => output.deleteSync(recursive: true));

  File pending() => File('${output.path}/$pendingFile');

  Future<void> noSum() async {}

  test('the parts still to come are named until the last is in', () async {
    layout.begin();
    expect(pending().readAsStringSync(), 'android\nwindows\n');

    await layout.lay(['windows'], () async {}, sum: noSum);
    expect(pending().readAsStringSync(), 'android\n');

    await layout.lay(['android'], () async {}, sum: noSum);
    expect(pending().existsSync(), isFalse);
  });

  test('parts go in one at a time, in the order they were ready', () async {
    layout.begin();
    final order = <String>[];
    final first = Completer<void>();

    final android = layout.lay(['android'], () async {
      order.add('android in');
      await first.future;
      order.add('android out');
    }, sum: noSum);
    final windows = layout.lay(['windows'], () async {
      order.add('windows');
    }, sum: noSum);
    await Future<void>.delayed(Duration.zero);
    first.complete();
    await Future.wait([android, windows]);

    expect(order, ['android in', 'android out', 'windows']);
  });

  test('a part that fails stays pending and the next still goes in', () async {
    layout.begin();

    await expectLater(
      layout.lay(
        ['android'],
        () async => throw StateError('no APK'),
        sum: noSum,
      ),
      throwsStateError,
    );
    await layout.lay(['windows'], () async {}, sum: noSum);

    expect(layout.pending, ['android']);
    expect(pending().readAsStringSync(), 'android\n');
  });

  test('the sum runs after each part, over what is laid out by then', () async {
    layout.begin();
    final seen = <List<String>>[];
    Future<void> sum() async => seen.add(layout.pending);

    await layout.lay(['android'], () async {}, sum: sum);
    await layout.lay(['windows'], () async {}, sum: sum);

    expect(seen, [
      ['android', 'windows'],
      ['windows'],
    ]);
  });

  test('a part whose sum fails stays pending past the next one', () async {
    layout.begin();

    await expectLater(
      layout.lay(
        ['android'],
        () async {},
        sum: () async => throw StateError('no sums'),
      ),
      throwsStateError,
    );
    await layout.lay(['windows'], () async {}, sum: noSum);

    expect(pending().readAsStringSync(), 'android\n');
  });

  test('a run of one half keeps what an earlier run left unlaid', () async {
    layout.begin();

    final retry = ReleaseLayout(output, ['windows'])..begin();
    expect(pending().readAsStringSync(), 'android\nwindows\n');
    await retry.lay(['windows'], () async {}, sum: noSum);
    expect(pending().readAsStringSync(), 'android\n');

    final last = ReleaseLayout(output, ['android'])..begin();
    await last.lay(['android'], () async {}, sum: noSum);
    expect(pending().existsSync(), isFalse);
  });

  test('a half laid for one architecture still owes the other', () async {
    final both = ReleaseLayout(output, ['windows-x64', 'windows-arm64'])
      ..begin();
    expect(both.pending, ['windows-x64', 'windows-arm64']);

    final one = ReleaseLayout(output, ['windows-x64'])..begin();
    await one.lay(['windows-x64'], () async {}, sum: noSum);

    expect(pending().readAsStringSync(), 'windows-arm64\n');
  });
}
