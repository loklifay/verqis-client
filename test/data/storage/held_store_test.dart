import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'held_store.dart';
import 'in_memory_secure_store.dart';

void main() {
  for (final held in StoreOperation.values) {
    test('only ${held.name} waits', () async {
      final release = Completer<void>();
      final store = HeldStore(InMemorySecureStore(), holds: held)
        ..held = release.future;
      final done = <StoreOperation>{};

      final running = [
        store.load().then((_) => done.add(StoreOperation.load)),
        store.save({'a': 1}).then((_) => done.add(StoreOperation.save)),
        store
            .update((entries) => {...entries, 'b': 2})
            .then((_) => done.add(StoreOperation.update)),
      ];
      await pumpEventQueue();

      expect(done, {...StoreOperation.values}..remove(held));
      release.complete();
      await Future.wait(running);
      expect(done, {...StoreOperation.values});
    });
  }
}
