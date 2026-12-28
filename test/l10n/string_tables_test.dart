import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/l10n/app_localizations_en.dart';
import 'package:verqis_client/l10n/string_tables.dart';

/// Knows only the assets it was given, like a build without the generated one.
final class _FakeBundle extends AssetBundle {
  _FakeBundle(this.assets);

  final Map<String, String> assets;

  int reads = 0;

  @override
  Future<ByteData> load(String key) async => throw UnimplementedError();

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    reads++;
    final String? content = assets[key];
    if (content == null) throw FlutterError('Unable to load asset: $key');
    return content;
  }
}

String table(String code) =>
    withStringTable(code, (table) => table.strings.join('|'), () => 'fallback');

const like = MessageTable(
  ['one', 'two'],
  [
    [0, ' of ', 1],
  ],
);

const whole = '{"strings": ["one", "two"], "templates": [[1, ": ", 0]]}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a table is read once and then answers without an await', () async {
    final bundle = _FakeBundle({stringTableAsset('xa'): whole});

    await readStringTable('xa', like: like, bundle: bundle);

    expect(readStringTable('xa', like: like, bundle: bundle), isNull);
    expect(bundle.reads, 1);
    expect(table('xa'), 'one|two');
  });

  test('a missing or short table leaves the fallback answering', () async {
    final bundle = _FakeBundle({
      stringTableAsset('xb'): '{"strings": ["one"], "templates": [[0, 1]]}',
    });

    await readStringTable('xb', like: like, bundle: bundle);
    await readStringTable('xc', like: like, bundle: bundle);

    expect(table('xb'), 'fallback');
    expect(table('xc'), 'fallback');
  });

  test('a table with anything but strings is refused', () {
    expect(
      () => storeStringTable(
        'xd',
        '{"strings": ["one", 2], "templates": [[0, 1]]}',
        like: like,
      ),
      throwsFormatException,
    );
  });

  test('one broken template refuses the whole table', () {
    for (final template in [
      '"text"',
      '[0, null, 1]',
      '[0, 1.5, 1]',
      '[0, [1], 1]',
      '[0, 1, 2]',
      '[-1, 0, 1]',
      '[0]',
    ]) {
      expect(
        () => storeStringTable(
          'xe',
          '{"strings": ["one", "two"], "templates": [$template]}',
          like: like,
        ),
        throwsFormatException,
        reason: template,
      );
    }
    expect(table('xe'), 'fallback');
  });

  test('a template takes its arguments in any order and more than once', () {
    expect(fillTemplate([1, ': ', 0, ', ', 1], [r'$a', 2]), r'2: $a, 2');
    expect(fillTemplate([0], ['']), '');
  });

  test('every locale but English ships its table in the bundle', () async {
    for (final locale in AppLocalizations.supportedLocales) {
      if (locale.languageCode == 'en') continue;
      final json = await rootBundle.loadString(
        stringTableAsset(locale.languageCode),
      );
      expect(
        () => storeStringTable('check', json, like: englishMessages),
        returnsNormally,
        reason: locale.languageCode,
      );
    }
  });

  test('the delegate answers in the locale whose table is read', () async {
    final russian = await AppLocalizations.delegate.load(const Locale('ru'));

    expect(russian.localeName, 'ru');
    expect(russian.commonShare, 'Поделиться');
    expect(russian.commonAlphaOf('Verqis'), 'Verqis (Альфа)');
  });
}
