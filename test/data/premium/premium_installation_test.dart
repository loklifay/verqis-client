import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/premium/premium_installation.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('installation');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  group('readPremiumInstallation', () {
    test('makes an id once and gives it back after', () async {
      final file = File('${directory.path}/verqis_installation');

      final first = await readPremiumInstallation(file);

      expect(
        first,
        matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab]')),
      );
      expect(await readPremiumInstallation(file), first);
    });

    test('what is not an id is replaced', () async {
      final file = File('${directory.path}/verqis_installation')
        ..writeAsStringSync('garbage');

      final made = await readPremiumInstallation(file);

      expect(made, isNot('garbage'));
      expect(file.readAsStringSync(), made);
    });

    test('a kept id that cannot be read now is not replaced', () async {
      final file = _Unreliable(File('${directory.path}/verqis_installation'));
      final kept = await readPremiumInstallation(file);
      file.reads = false;

      await expectLater(
        readPremiumInstallation(file),
        throwsA(const StorageFailure(StorageFailureReason.unreadable)),
      );

      file.reads = true;
      expect(await readPremiumInstallation(file), kept);
    });

    test('an id that could not be kept is not handed out', () async {
      final file = _Unreliable(File('${directory.path}/verqis_installation'))
        ..writes = false;

      await expectLater(
        readPremiumInstallation(file),
        throwsA(const StorageFailure(StorageFailureReason.writeFailed)),
      );

      file.writes = true;
      final made = await readPremiumInstallation(file);
      expect(await readPremiumInstallation(file), made);
    });
  });
}

/// A disk that refuses a read or a write while told to.
final class _Unreliable implements File {
  _Unreliable(this._file);

  final File _file;
  bool reads = true;
  bool writes = true;

  @override
  String get path => _file.path;

  @override
  Directory get parent => _file.parent;

  @override
  Future<bool> exists() => _file.exists();

  @override
  Future<String> readAsString({Encoding encoding = utf8}) {
    if (!reads) throw FileSystemException('Refused', path);
    return _file.readAsString(encoding: encoding);
  }

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) {
    if (!writes) throw FileSystemException('Refused', path);
    return _file.writeAsString(
      contents,
      mode: mode,
      encoding: encoding,
      flush: flush,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
