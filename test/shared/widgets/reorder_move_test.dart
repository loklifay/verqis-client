import 'package:verqis_client/shared/widgets/reorder_move.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const ids = <Object>['a', 'b', 'c'];
  late ReorderMove move;

  setUp(() => move = ReorderMove());

  test('a lifted item is shown where it is carried, and back outside', () {
    move.lift(0);
    expect(move.shown(ids), ids);

    move.over(2);
    expect(move.shown(ids), ['b', 'c', 'a']);

    move.leave();
    expect(move.shown(ids), ids);

    move.land();
    expect(move.carrying, isFalse);
    expect(move.moving, isFalse);
  });

  test('a drop holds the new order until the ids change', () {
    move.lift(0);
    move.over(1);

    expect(move.drop(ids, 0), 1);
    expect(move.shown(ids), ['b', 'a', 'c']);
    expect(move.shown([...ids]), ['b', 'a', 'c'], reason: 'equal ids');
    expect(move.moving, isTrue);

    expect(move.shown(['b', 'c']), ['b', 'c']);
    expect(move.moving, isFalse);
  });

  test('a drop on its own place, or of nothing lifted here, holds nothing', () {
    move.lift(1);
    expect(move.drop(ids, 1), isNull);
    expect(move.moving, isFalse);

    expect(move.drop(ids, 2), isNull);
    expect(move.shown(ids), ids);
  });

  test('the next lift lets a held order go', () {
    move.hold(ids, 2, 0);
    expect(move.shown(ids), ['c', 'a', 'b']);

    move.lift(0);
    expect(move.shown(ids), ids);
  });
}
