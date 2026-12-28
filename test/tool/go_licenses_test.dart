import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/go_licenses.dart';

/// SHA-256 of `MIT License\n`, the whole licence these tests pretend a module
/// carries.
const String mitDigest =
    '267f7a2e19dfa9df99af774520985a0e521925293ea5b7e767ab06969d06bf91';

const PinnedLicense pinned = PinnedLicense(
  module: 'example.com/module/v2',
  spdx: 'MIT',
  digest: mitDigest,
  risk: 'the default branch of the fork carries GPL-3.0',
);

void main() {
  late Directory module;

  setUp(() => module = Directory.systemTemp.createTempSync('go_licenses'));
  tearDown(() => module.deleteSync(recursive: true));

  test('the licence a module is pinned to raises nothing', () async {
    File('${module.path}/LICENSE').writeAsStringSync('MIT License\n');

    expect(await licenseComplaintIn(module, pinned), isNull);
  });

  test('a licence that changed is reported with both digests', () async {
    File('${module.path}/LICENSE')
        .writeAsStringSync('GNU GENERAL PUBLIC LICENSE\n');

    final complaint = await licenseComplaintIn(
      module,
      pinned,
      version: 'v2.7.0',
    );

    expect(complaint, contains('example.com/module/v2 v2.7.0'));
    expect(complaint, contains(mitDigest));
    expect(complaint, contains('the default branch of the fork carries'));
  });

  test('a module without a licence file is reported too', () async {
    expect(
      await licenseComplaintIn(module, pinned),
      contains('no licence file'),
    );
  });

  test('COPYING counts as the licence file', () async {
    File('${module.path}/COPYING').writeAsStringSync('MIT License\n');

    expect(await licenseComplaintIn(module, pinned), isNull);
  });
}
