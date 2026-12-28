import 'dart:typed_data';

import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/storage/chosen_file_store.dart';

final class MemoryFileStore implements ChosenFileStore {
  Uint8List? bytes;
  int reads = 0;

  @override
  Future<Uint8List?> read() async {
    reads++;
    return bytes;
  }

  @override
  Future<Result<void>> write(Uint8List bytes) async {
    this.bytes = bytes;
    return const Result.success(null);
  }

  @override
  Future<void> delete() async => bytes = null;
}
