import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/build_lock.dart';
import '../data/until.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('build_lock'));

  tearDown(() => root.deleteSync(recursive: true));

  // Windows ties a lock to its handle, elsewhere it belongs to the process.
  test('a second build waits for the first and says why', () async {
    final String path = '${root.path}/build/native.lock';
    final List<String> said = <String>[];

    final RandomAccessFile first = await holdBuildLock(
      path: path,
      say: said.add,
    );
    expect(said, isEmpty);

    final Future<RandomAccessFile> second = holdBuildLock(
      path: path,
      say: said.add,
    );
    await until('the notice', () => said.isNotEmpty);
    expect(said, <String>['Waiting for another native build to release $path']);

    await first.close();
    await (await second.timeout(const Duration(seconds: 5))).close();
  }, skip: !Platform.isWindows);
}
