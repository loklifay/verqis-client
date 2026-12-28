import 'package:verqis_client/shared/widgets/app_pick.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const order = ['a', 'b', 'c', 'd', 'e'];

  test('a press picks a row and a second one unpicks it', () {
    final anchor = AppPickAnchor<String>();

    final picked = anchor.pick(null, 'b', AppPickGesture.toggle, order);
    expect(picked, {'b'});
    expect(anchor.pick(picked, 'b', AppPickGesture.tap, order), isEmpty);
  });

  test('Shift takes every row from the last one picked without it', () {
    final anchor = AppPickAnchor<String>();

    final first = anchor.pick(null, 'd', AppPickGesture.tap, order);
    expect(anchor.pick(first, 'b', AppPickGesture.range, order), {
      'b',
      'c',
      'd',
    });
  });

  test('a second Shift press replaces the range and keeps the rest', () {
    final anchor = AppPickAnchor<String>();

    var picked = anchor.pick(null, 'a', AppPickGesture.tap, order);
    picked = anchor.pick(picked, 'e', AppPickGesture.toggle, order);
    picked = anchor.pick(picked, 'c', AppPickGesture.range, order);
    expect(picked, {'a', 'c', 'd', 'e'});

    expect(anchor.pick(picked, 'd', AppPickGesture.range, order), {
      'a',
      'd',
      'e',
    });
  });

  test('Shift arrows move the end of the range a row at a time', () {
    final anchor = AppPickAnchor<String>();

    var picked = anchor.pick(null, 'b', AppPickGesture.toggle, order);
    picked = anchor.extend(picked, 1) ?? picked;
    picked = anchor.extend(picked, 1) ?? picked;
    expect(picked, {'b', 'c', 'd'});

    picked = anchor.extend(picked, -1) ?? picked;
    expect(picked, {'b', 'c'});
    picked = anchor.extend(picked, -1) ?? picked;
    picked = anchor.extend(picked, -1) ?? picked;
    expect(picked, {'a', 'b'});
    expect(anchor.extend(picked, -1), {'a', 'b'}, reason: 'the top stops it');
  });

  test('what was picked from outside stays when a range moves', () {
    final anchor = AppPickAnchor<String>();

    anchor.pick(null, 'c', AppPickGesture.toggle, order);
    expect(anchor.extend({...order}, -1), {...order});
    expect(AppPickAnchor<String>().extend({'a'}, 1), isNull);
  });

  test('Shift with nothing to start from, or from another list, toggles', () {
    final anchor = AppPickAnchor<String>();

    expect(anchor.pick(null, 'c', AppPickGesture.range, order), {'c'});
    expect(anchor.pick({'c'}, 'x', AppPickGesture.range, const ['x', 'y']), {
      'c',
      'x',
    });
  });
}
