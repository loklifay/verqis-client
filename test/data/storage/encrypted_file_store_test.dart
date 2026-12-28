import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/storage/encrypted_file_store.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'document_holder.dart' show documentHeld;
import 'in_memory_secure_store.dart';

const Map<String, Object?> _entries = {
  'Servers/serversList': [
    {'description': 'Test server', 'hostName': '203.0.113.10'},
  ],
  'Servers/defaultServerId': 'a',
};

void main() {
  late Directory directory;
  late File file;
  late InMemorySecretKeyStore keys;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('verqis_store_test');
    file = File('${directory.path}${Platform.pathSeparator}storage.json');
    keys = InMemorySecretKeyStore();
  });

  tearDown(() => directory.deleteSync(recursive: true));

  EncryptedFileStore store() => EncryptedFileStore(keys, file);

  Map<String, Object?> loaded(Result<Map<String, Object?>> result) =>
      switch (result) {
        Success(:final value) => value,
        Failure(:final failure) => fail('expected entries, got $failure'),
      };

  test('an absent file reads as an empty store', () async {
    expect(loaded(await store().load()), isEmpty);
  });

  test('what was written comes back', () async {
    await store().save(_entries);

    expect(loaded(await store().load()), _entries);
  });

  test('nothing readable reaches the disk', () async {
    await store().save(_entries);

    expect(file.readAsStringSync(), isNot(contains('203.0.113.10')));
    expect(file.readAsStringSync(), isNot(contains('Test server')));
  });

  test('the first write creates the key in the keychain', () async {
    expect(keys.key, isNull);

    await store().save(_entries);

    expect(keys.key, hasLength(32));
  });

  test('a lost key leaves the file alone and reports it', () async {
    await store().save(_entries);
    final written = file.readAsStringSync();
    keys.key = null;

    final result = await store().load();

    expect(
      result,
      isA<Failure<Map<String, Object?>>>().having(
        (failure) => failure.failure,
        'failure',
        const StorageFailure(StorageFailureReason.lost),
      ),
    );
    expect(file.readAsStringSync(), written);
  });

  test('a silent keychain keeps its key and its documents', () async {
    await store().save(_entries);
    final written = file.readAsStringSync();
    final key = keys.key;
    keys.answer = const SecretKeyUnavailable();

    final result = await store().save({'Servers/defaultServerId': 'b'});

    expect(
      result,
      isA<Failure<void>>().having(
        (failure) => failure.failure,
        'failure',
        const StorageFailure(StorageFailureReason.writeFailed),
      ),
    );
    expect(file.readAsStringSync(), written);

    keys.key = key;
    expect(loaded(await store().load()), _entries);
  });

  test('a silent keychain reports the read as retryable', () async {
    await store().save(_entries);
    keys.answer = const SecretKeyUnavailable();

    expect(
      await store().load(),
      isA<Failure<Map<String, Object?>>>().having(
        (failure) => failure.failure,
        'failure',
        const StorageFailure(StorageFailureReason.keychainUnavailable),
      ),
    );
  });

  test('the code the keychain failed with travels with the failure', () async {
    await store().save(_entries);
    keys.answer = const SecretKeyUnavailable(detail: '0x8009000B');

    expect(
      await store().load(),
      isA<Failure<Map<String, Object?>>>().having(
        (failure) => (failure.failure as StorageFailure).detail,
        'detail',
        '0x8009000B',
      ),
    );
  });

  test('a key the keychain will not keep leaves no file behind', () async {
    keys.keeps = false;

    final result = await store().save(_entries);

    expect(
      result,
      isA<Failure<void>>().having(
        (failure) => failure.failure,
        'failure',
        const StorageFailure(StorageFailureReason.writeFailed),
      ),
    );
    expect(file.existsSync(), isFalse);
  });

  test('a keychain that lost the key says the data is gone', () async {
    await store().save(_entries);
    keys.answer = const SecretKeyLost();

    expect(
      await store().load(),
      isA<Failure<Map<String, Object?>>>().having(
        (failure) => failure.failure,
        'failure',
        const StorageFailure(StorageFailureReason.lost),
      ),
    );
  });

  test('a write after the key was lost starts a new one', () async {
    await store().save(_entries);
    keys.answer = const SecretKeyLost();

    expect(await store().save(_entries), isA<Success<void>>());
    expect(loaded(await store().load()), _entries);
  });

  test('another key does not decrypt the file', () async {
    await store().save(_entries);
    keys.key = List.filled(32, 7);

    expect(await store().load(), isA<Failure<Map<String, Object?>>>());
  });

  test('a damaged file is unreadable rather than fatal', () async {
    await store().save(_entries);
    final envelope =
        jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    envelope['data'] = base64.encode(const [1, 2, 3, 4]);
    file.writeAsStringSync(jsonEncode(envelope));

    expect(await store().load(), isA<Failure<Map<String, Object?>>>());
  });

  test('a file that is not an envelope at all is unreadable', () async {
    file.writeAsStringSync('this is not json');

    expect(await store().load(), isA<Failure<Map<String, Object?>>>());
  });

  test('a second write replaces the first', () async {
    await store().save(_entries);
    await store().save({'Servers/defaultServerId': 'b'});

    expect(loaded(await store().load()), {'Servers/defaultServerId': 'b'});
  });

  group('a document sealed on another isolate', () {
    final large = <String, Object?>{
      'Servers/serversList': [
        for (var index = 0; index < 2000; index++)
          {
            'description': 'Server $index',
            'hostName': '203.0.113.${index % 250}',
          },
      ],
    };

    test('comes back whole', () async {
      await store().save(large);

      expect(file.lengthSync(), greaterThan(64 * 1024));
      expect(loaded(await store().load()), large);
    });

    test('is unreadable rather than fatal once damaged', () async {
      await store().save(large);
      final envelope =
          jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      envelope['mac'] = base64.encode(List.filled(16, 0));
      file.writeAsStringSync(jsonEncode(envelope));

      expect(
        await store().load(),
        isA<Failure<Map<String, Object?>>>().having(
          (failure) => failure.failure,
          'failure',
          const StorageFailure(StorageFailureReason.unreadable),
        ),
      );
    });
  });

  test('concurrent writes neither fail nor leave a staged file', () async {
    // One instance backs each document in the app.
    final shared = store();
    final results = await Future.wait([
      for (var i = 0; i < 8; i++)
        shared.save({'Servers/defaultServerId': '$i'}),
    ]);

    expect(results, everyElement(isA<Success<void>>()));
    expect(loaded(await store().load()), isNotEmpty);
    expect(
      directory.listSync().whereType<File>().where(
        (entry) => entry.path.endsWith('.tmp'),
      ),
      isEmpty,
      reason: 'a staged write was left behind',
    );
  });

  test('two holders of one document, as the window and the console are, keep '
      'both of the changes they make at once', () async {
    await store().save(const {});
    final window = store();
    final console = store();

    final results = await Future.wait([
      for (var i = 0; i < 8; i++)
        (i.isEven ? window : console).update(
          (entries) => {...entries, 'key$i': i},
        ),
    ]);

    expect(results, everyElement(isA<Success<Map<String, Object?>>>()));
    expect(loaded(await store().load()), {
      for (var i = 0; i < 8; i++) 'key$i': i,
    });
  });

  group('a document another process holds', () {
    late Process console;

    setUp(() async {
      keys.key = List.filled(32, 1);
      await store().save(const {});
      console = await _holderOf(file);
      addTearDown(console.kill);
    });

    test('waits for that process, and the changes of both are kept', () async {
      final window = store().update((entries) => {...entries, 'window': true});

      await expectLater(
        window.timeout(const Duration(milliseconds: 300)),
        throwsA(isA<TimeoutException>()),
      );
      console.stdin.writeln();
      await console.stdin.flush();

      expect(await console.exitCode.timeout(_patience), 0);
      expect(
        await window.timeout(_patience),
        isA<Success<Map<String, Object?>>>(),
      );
      expect(loaded(await store().load()), {'console': true, 'window': true});
    }, timeout: _twoProcesses);

    test('is let go when that process dies', () async {
      final window = store().update((entries) => {...entries, 'window': true});

      await expectLater(
        window.timeout(const Duration(milliseconds: 300)),
        throwsA(isA<TimeoutException>()),
      );
      console.kill(ProcessSignal.sigkill);

      expect(
        await window.timeout(_patience),
        isA<Success<Map<String, Object?>>>(),
      );
      expect(loaded(await store().load()), {'window': true});
    }, timeout: _twoProcesses);
  });

  test('the first writes of two documents at once share one key', () async {
    final gated = _GatedKeys(keys, holdReads: 2);
    final other = File('${directory.path}${Platform.pathSeparator}other.json');

    final results = await Future.wait([
      EncryptedFileStore(gated, file).save(_entries),
      EncryptedFileStore(
        gated,
        other,
      ).save({'Ssh/knownHosts': <String, Object?>{}}),
    ]);

    expect(results, everyElement(isA<Success<void>>()));
    expect(loaded(await store().load()), _entries);
    expect(loaded(await EncryptedFileStore(keys, other).load()), {
      'Ssh/knownHosts': <String, Object?>{},
    });
  });

  test('every write uses a fresh nonce', () async {
    await store().save(_entries);
    final first = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    await store().save(_entries);
    final second = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;

    expect(first['nonce'], isNot(second['nonce']));
  });
}

/// `document_holder.dart` on [document], once it has the document held. The
/// Dart it runs on is the one beside the engine that runs this test.
Future<Process> _holderOf(File document) async {
  final cache = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  final process = await Process.start('${cache.path}/dart-sdk/bin/dart', [
    '--packages=.dart_tool/package_config.json',
    'test/data/storage/document_holder.dart',
    document.path,
  ]);
  final complaints = process.stderr.transform(utf8.decoder).join();
  final said = await process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .firstWhere((line) => line == documentHeld, orElse: () => '')
      .timeout(_patience, onTimeout: () => 'nothing');
  if (said != documentHeld) {
    process.kill();
    fail('the other process never held the document: ${await complaints}');
  }
  return process;
}

/// Another process compiles its script before it starts.
const Timeout _twoProcesses = Timeout(Duration(minutes: 1));
const Duration _patience = Duration(seconds: 25);

/// Holds the first [holdReads] reads until all of them have been asked, so the
/// writers that asked them all find the keychain as it was before any wrote.
final class _GatedKeys implements SecretKeyStore {
  _GatedKeys(this._keys, {required int holdReads}) : _held = holdReads;

  final SecretKeyStore _keys;
  int _held;
  final Completer<void> _released = Completer<void>();

  @override
  Future<SecretKeyAnswer> read() async {
    if (_held > 0) {
      if (--_held == 0) _released.complete();
      await _released.future;
    }
    return _keys.read();
  }

  @override
  Future<bool> write(List<int> key) => _keys.write(key);

  @override
  Future<bool> delete() => _keys.delete();
}
