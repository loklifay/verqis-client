import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/saved_xray_sets.dart';
import '../../data/storage/storage_providers.dart';

part 'xray_sets_providers.g.dart';

const AppLogger _logger = AppLogger('xray');

/// An unreadable store must leave the settings screen working without the
/// list.
@Riverpod(keepAlive: true)
class SavedXraySetsController extends _$SavedXraySetsController {
  @override
  Future<SavedXraySets> build() async {
    switch (await (await _repository()).load()) {
      case Success(:final value):
        return value;
      case Failure(:final failure):
        _logger.failure('Could not read the saved XRay sets', failure);
        return SavedXraySets.empty;
    }
  }

  Future<Result<void>> save(SavedXraySet set) async =>
      _write((await future).saved(set));

  Future<Result<void>> forget(String id) async =>
      _write((await future).removed(id));

  /// At [index], where it stood before [forget].
  Future<Result<void>> putBack(SavedXraySet set, int index) async {
    final others = [
      for (final entry in (await future).sets)
        if (entry.id != set.id) entry,
    ];
    return _write(
      SavedXraySets([...others]..insert(index.clamp(0, others.length), set)),
    );
  }

  Future<Result<void>> _write(SavedXraySets sets) async {
    state = AsyncData(sets);
    final written = await (await _repository()).save(sets);
    if (written case Failure(:final failure)) {
      _logger.failure('Could not store the saved XRay sets', failure);
    }
    return written;
  }

  Future<SavedXraySetsRepository> _repository() async =>
      SavedXraySetsRepository(
        await ref.read(savedXraySetsStoreProvider.future),
      );
}
