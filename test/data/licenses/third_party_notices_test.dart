import 'package:verqis_client/data/licenses/notices_format.dart';
import 'package:verqis_client/data/licenses/third_party_notices.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Knows only the assets it was given, like a build without the generated one.
final class _FakeBundle extends AssetBundle {
  _FakeBundle(this.assets);

  final Map<String, String> assets;

  @override
  Future<ByteData> load(String key) async => throw UnimplementedError();

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    final String? content = assets[key];
    if (content == null) throw FlutterError('Unable to load asset: $key');
    return content;
  }
}

String entry(List<String> components, String text) =>
    '${components.join('\n')}\n\n$text\n$noticesSeparator\n';

void main() {
  test('a build without the asset shows the pub half rather than failing', () {
    expect(
      loadThirdPartyNotices(_FakeBundle(<String, String>{})),
      completion(isEmpty),
    );
  });

  test('the asset is read from the bundle', () async {
    final bundle = _FakeBundle(<String, String>{
      thirdPartyAsset: entry(<String>['wintun'], 'Prebuilt Binaries License'),
    });

    final notices = await loadThirdPartyNotices(bundle);

    expect(notices.single.text, 'Prebuilt Binaries License');
  });

  test('an entry is registered under every component it names', () async {
    LicenseRegistry.reset();
    addTearDown(LicenseRegistry.reset);
    registerThirdPartyNotices(
      _FakeBundle(<String, String>{
        thirdPartyAsset: entry(<String>['wintun', 'wintun.dll'], 'text'),
      }),
    );

    final entries = await LicenseRegistry.licenses.toList();

    expect(entries.single.packages, <String>['wintun', 'wintun.dll']);
  });

  test(
    'the document puts the application first and flattens the rest',
    () async {
      LicenseRegistry.reset();
      addTearDown(LicenseRegistry.reset);
      registerThirdPartyNotices(
        _FakeBundle(<String, String>{
          thirdPartyAsset:
              entry(<String>['wintun'], 'Prebuilt Binaries License') +
              entry(<String>[
                applicationComponent,
              ], 'GNU GENERAL PUBLIC LICENSE'),
        }),
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final document = await container.read(licenseDocumentProvider.future);

      expect(document.first, isA<LicenseHeading>());
      expect(
        (document.first as LicenseHeading).components.single,
        applicationComponent,
      );
      expect(document.whereType<LicenseHeading>(), hasLength(2));
      expect(document.whereType<LicenseBody>(), isNotEmpty);
    },
  );

  test('the saved document is written in the format of the asset', () {
    final document = <LicenseLine>[
      const LicenseHeading(<String>['one', 'two']),
      const LicenseBody(LicenseParagraph('a paragraph', 0)),
      const LicenseBody(LicenseParagraph('an indented one', 2)),
      const LicenseHeading(<String>['three']),
      const LicenseBody(
        LicenseParagraph('centred', LicenseParagraph.centeredIndent),
      ),
    ];

    final text = renderLicenseDocument(document);
    final notices = parseNotices(text);

    expect(notices, hasLength(2));
    expect(notices.first.components, <String>['one', 'two']);
    expect(notices.first.text, contains('a paragraph'));
    expect(notices.first.text, contains('      an indented one'));
    expect(notices.last.components.single, 'three');
    expect(notices.last.text, 'centred');
  });

  test('an empty document is an empty file rather than a lone separator', () {
    expect(renderLicenseDocument(const <LicenseLine>[]), isEmpty);
  });
}
