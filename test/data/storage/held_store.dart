import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/storage/secure_store.dart';

enum StoreOperation { load, save, update }

/// Holds back one operation while [held] is pending, as a slow disk would. The
/// rest go straight through, an update in the one turn the store gives it.
final class HeldStore implements SecureStore {
  HeldStore(this._store, {required this.holds});

  final SecureStore _store;
  final StoreOperation holds;

  Future<void>? held;

  Future<void> _turnOf(StoreOperation operation) async {
    if (operation == holds) await held;
  }

  @override
  Future<Result<Map<String, Object?>>> load() async {
    await _turnOf(StoreOperation.load);
    return _store.load();
  }

  @override
  Future<Result<void>> save(Map<String, Object?> entries) async {
    await _turnOf(StoreOperation.save);
    return _store.save(entries);
  }

  @override
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  ) async {
    await _turnOf(StoreOperation.update);
    return _store.update(change);
  }
}
