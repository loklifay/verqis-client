import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/rule_list_store.dart';

void main() {
  late Directory root;
  late RuleListStore store;
  final written = writeRuleList(names: ['cdn.example'], zones: ['example']);
  final digest = written.description.digest;

  setUp(() {
    root = Directory.systemTemp.createTempSync('rule-lists');
    store = RuleListStore(() async => root);
  });
  tearDown(() => root.deleteSync(recursive: true));

  File fileOf(String name) =>
      File('${root.path}/${RuleListStore.directoryName}/$name');

  test('a list is kept by its digest and read back whole', () async {
    expect(await store.write(digest, written.file), isTrue);

    expect(await store.held(), {digest});
    expect(await store.read(digest), written.file);
    expect(fileOf(RuleListStore.fileName(digest)).existsSync(), isTrue);
  });

  test('a file that no longer hashes to its name is not read', () async {
    await store.write(digest, written.file);
    fileOf(RuleListStore.fileName(digest)).writeAsStringSync('changed');

    expect(await store.read(digest), isNull);
  });

  test('a changed file is told apart until it is written again', () async {
    await store.write(digest, written.file);
    expect(await store.intact({digest}), {digest});

    fileOf(RuleListStore.fileName(digest)).writeAsStringSync('changed');
    expect(await store.held(), {digest});
    expect(await store.intact({digest}), isEmpty);
    expect(await store.held(), isEmpty);

    await store.write(digest, written.file);
    expect(await store.held(), {digest});
    expect(await store.intact({digest}), {digest});
  });

  test('a file is hashed once until it changes', () async {
    await store.write(digest, written.file);
    final file = fileOf(RuleListStore.fileName(digest));
    await store.intact({digest});
    final stamp = file.lastModifiedSync();
    file
      ..writeAsBytesSync(Uint8List(written.file.length))
      ..setLastModifiedSync(stamp);

    expect(await store.intact({digest}), {digest});
  });

  test('a list not kept reads as none', () async {
    expect(await store.read(digest), isNull);
    expect(await store.held(), isEmpty);
  });

  test('tidying keeps what is named and drops the rest', () async {
    final other = writeRuleList(names: ['other.example'], zones: const []);
    await store.write(digest, written.file);
    await store.write(other.description.digest, other.file);
    fileOf('${RuleListStore.fileName(digest)}.partial').writeAsStringSync('');

    await store.retain({digest});

    expect(await store.held(), {digest});
    expect(
      fileOf('${RuleListStore.fileName(digest)}.partial').existsSync(),
      isFalse,
    );
  });

  test('without a directory nothing is kept and nothing breaks', () async {
    final nowhere = RuleListStore(() async => null);

    expect(await nowhere.write(digest, written.file), isFalse);
    expect(await nowhere.held(), isEmpty);
    expect(await nowhere.intact({digest}), isEmpty);
    expect(await nowhere.read(digest), isNull);
    await nowhere.retain(const {});
  });

  test('the lists a session config names are read off its text', () {
    final config = jsonEncode(<String, Object?>{
      'domainRules': [
        <String, Object?>{
          'kind': 'list',
          'value': digest,
          'direction': 'bypass',
        },
        <String, Object?>{
          'kind': 'zone',
          'value': 'example.org',
          'direction': 'bypass',
        },
      ],
    });

    expect(ruleListsInConfig(config), {digest});
  });
}
