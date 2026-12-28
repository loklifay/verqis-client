import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/shared/share/import_strategy.dart';

void main() {
  test('only the examples shown are worked out', () {
    var asked = 0;
    final values = Iterable.generate(30000, (index) {
      asked++;
      return 'site$index.example';
    });

    final (:examples, :more) = importExamples(values, count: 30000);

    expect(examples, hasLength(10));
    expect(examples.last, 'site9.example');
    expect(more, 29990);
    expect(asked, 10);
  });

  test('a short part is shown whole', () {
    expect(importExamples(['a.example'], count: 1).more, 0);
  });
}
