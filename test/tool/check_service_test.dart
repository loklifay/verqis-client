import 'package:flutter_test/flutter_test.dart';

import '../../tool/check_service.dart';

void main() {
  test('the files a test takes from the client are read out of its source', () {
    expect(
      clientFiles('''
const casesPath = "../../../verqis-client/test/data/cases.json"

const (
	signedReleasePath = "../../../../verqis-client/test/data/release.json"
	clientKeyPath     = "../verqis-client/lib/key.dart"
	ownPath           = "testdata/own.json"
)

// Not read: ../../verqis-client/README.md
'''),
      ['test/data/cases.json', 'test/data/release.json', 'lib/key.dart'],
    );
  });

  test('a path put together from parts is not passed over', () {
    expect(
      clientFiles('''
const clientPath = "../../../verqis-client/"
const client     = "../../../verqis-client"
const cases      = "../../../verqis-client/test/data/" + name
'''),
      ['', '', 'test/data/'],
    );
  });
}
