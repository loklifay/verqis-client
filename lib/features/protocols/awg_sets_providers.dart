import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/saved_awg_sets.dart';
import '../../data/storage/storage_providers.dart';

part 'awg_sets_providers.g.dart';

const AppLogger _logger = AppLogger('awg');

/// An unreadable store must leave the generator working without the list.
@Riverpod(keepAlive: true)
class SavedAwgSetsController extends _$SavedAwgSetsController {
  @override
  Future<SavedAwgSets> build() async {
    switch (await (await _repository()).load()) {
      case Success(:final value):
        return value;
      case Failure(:final failure):
        _logger.failure('Could not read the saved obfuscation sets', failure);
        return SavedAwgSets.empty;
    }
  }

  Future<void> save(String name, Map<String, Object?> settings) async =>
      _write((await future).saved(name, settings));

  Future<void> forget(String name) async =>
      _write((await future).removed(name));

  /// At [index], where it stood before [forget]. A set saved since under
  /// the same name gives way to it.
  Future<void> putBack(SavedAwgSet set, int index) async {
    final others = [
      for (final entry in (await future).sets)
        if (entry.name != set.name) entry,
    ];
    await _write(
      SavedAwgSets([...others]..insert(index.clamp(0, others.length), set)),
    );
  }

  Future<void> _write(SavedAwgSets sets) async {
    state = AsyncData(sets);
    final written = await (await _repository()).save(sets);
    if (written case Failure(:final failure)) {
      _logger.failure('Could not store the saved obfuscation sets', failure);
    }
  }

  Future<SavedAwgSetsRepository> _repository() async =>
      SavedAwgSetsRepository(await ref.read(savedAwgSetsStoreProvider.future));
}
