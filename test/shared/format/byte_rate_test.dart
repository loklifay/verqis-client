import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/format/byte_rate.dart';

void main() {
  late AppLocalizations russian;

  setUpAll(() async {
    russian = await AppLocalizations.delegate.load(const Locale('ru'));
  });

  test('a fraction is written with a point in every language', () {
    expect(formatByteAmount(4300000, russian), '4.1 МБ');
    expect(formatByteRate(1536, russian), '1.5 КБ/с');
    expect(formatByteFigure(1536, ByteScale.kilobytes), '1.5');
  });

  group('one scale for a column', () {
    test('keeps one decimal however large or small the figure', () {
      expect(formatByteFigure(0, ByteScale.megabytes), '0.0');
      expect(formatByteFigure(2560, ByteScale.megabytes), '0.0');
      expect(
        formatByteFigure(1900 * 1024 * 1024, ByteScale.megabytes),
        '1900.0',
      );
      expect(
        formatByteFigure(3 * 1024 * 1024 * 1024, ByteScale.gigabytes),
        '3.0',
      );
    });

    test('names its unit without a figure', () {
      expect(byteScaleUnit(ByteScale.megabytes, russian), 'МБ');
      expect(
        byteScaleUnit(ByteScale.kilobytes, russian, perSecond: true),
        'КБ/с',
      );
    });
  });
}
