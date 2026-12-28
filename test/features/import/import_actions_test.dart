import 'dart:convert';

import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/config/qr_chunks.dart';
import 'package:verqis_client/features/import/import_actions.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../data/config/config_fixtures.dart';

void main() {
  late AppLocalizations l10n;
  late ProviderContainer container;
  late List<ImportedConfig> configs;
  late List<String> texts;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    container = ProviderContainer();
    configs = [];
    texts = [];
  });

  tearDown(() => container.dispose());

  Future<List<String>> read(List<String> codes) async {
    await openQrCodes(
      codes,
      toasts: container.read(toastQueueProvider.notifier),
      l10n: l10n,
      onConfig: (config) async => configs.add(config),
      onText: (text) async => texts.add(text),
    );
    return [
      for (final toast in container.read(toastQueueProvider).visible)
        toast.title,
    ];
  }

  List<String> series(String document) => encodeQrChunks(utf8.encode(document));

  test('a whole series is a config and a lone code its text', () async {
    expect(await read(series(jsonEncode(amneziaServerJson()))), isEmpty);
    expect(configs, hasLength(1));
    expect(texts, isEmpty);

    expect(await read(['https://panel.example/sub']), isEmpty);
    expect(configs, hasLength(1));
    expect(texts, ['https://panel.example/sub']);
  });

  testWidgets('no code, a series short of some and a broken one are told', (
    tester,
  ) async {
    final long = series(jsonEncode(openVpnBundleServerJson()));
    expect(long.length, greaterThan(1));

    expect(await read(const []), [l10n.importQrPictureNoCode]);
    expect(
      await read([long.first]),
      contains(l10n.importQrProgress(1, long.length)),
    );
    expect(await read(series('not a config')), hasLength(3));
    expect(configs, isEmpty);
    expect(texts, isEmpty);
    await tester.pump(const Duration(minutes: 1));
  });
}
