import 'dart:math';

import 'package:verqis_client/app/theme/icon_gradient.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const int edge = 32;

  int at(List<int> pixels, int x, int y) =>
      pixels[(y * edge + x) * 4] << 16 |
      pixels[(y * edge + x) * 4 + 1] << 8 |
      pixels[(y * edge + x) * 4 + 2];

  int distance(int left, int right) =>
      ((left >> 16 & 0xFF) - (right >> 16 & 0xFF)).abs() +
      ((left >> 8 & 0xFF) - (right >> 8 & 0xFF)).abs() +
      ((left & 0xFF) - (right & 0xFF)).abs();

  group('palettes', () {
    test('a palette carries between two and five colours', () {
      expect(() => IconGradient(const <int>[0x112233]), throwsArgumentError);
      expect(
        () => IconGradient(const <int>[1, 2, 3, 4, 5, 6]),
        throwsArgumentError,
      );
    });

    test('every shipped palette is one a gradient can be made of', () {
      for (final MapEntry(key: name, value: gradient)
          in iconGradientPresets.entries) {
        expect(
          gradient.colours.length,
          inInclusiveRange(minPaletteColours, maxPaletteColours),
          reason: name,
        );
      }
    });

    test('a signature names its palette and reads back as one', () {
      for (final gradient in iconGradientPresets.values) {
        expect(IconGradient.parse(gradient.signature), gradient);
      }
      expect(IconGradient.parse('00c6fb-005bea'), isNotNull);
      expect(IconGradient.parse('00c6fb'), isNull);
      expect(IconGradient.parse('nonsense-005bea'), isNull);
      expect(IconGradient.parse('c6fb-005bea'), isNull);
    });
  });

  group('the field', () {
    test('covers the square opaquely and answers the same way twice', () {
      final gradient = iconGradientPresets['ocean']!;
      final once = renderGradientField(gradient, edge);
      final twice = renderGradientField(gradient, edge);

      expect(once.length, edge * edge * 4);
      expect(once, twice);
      for (var index = 3; index < once.length; index += 4) {
        expect(once[index], 0xFF);
      }
    });

    test('a two-colour palette is a ramp from the first to the second', () {
      final gradient = iconGradientPresets['ocean']!;
      final pixels = renderGradientField(gradient, edge);
      final first = gradient.colours.first;
      final last = gradient.colours.last;

      expect(
        distance(at(pixels, edge ~/ 2, 0), first),
        lessThan(distance(at(pixels, edge ~/ 2, 0), last)),
      );
      expect(
        distance(at(pixels, edge ~/ 2, edge - 1), last),
        lessThan(distance(at(pixels, edge ~/ 2, edge - 1), first)),
      );
    });

    test('a three-colour palette puts each colour at its own point', () {
      final gradient = iconGradientPresets['sunset']!;
      final pixels = renderGradientField(gradient, edge);
      final [top, left, right] = gradient.colours;

      expect(
        distance(at(pixels, edge ~/ 2, 1), top),
        lessThan(distance(at(pixels, edge ~/ 2, 1), left)),
      );
      expect(
        distance(at(pixels, 2, edge - 3), left),
        lessThan(distance(at(pixels, 2, edge - 3), right)),
      );
      expect(
        distance(at(pixels, edge - 3, edge - 3), right),
        lessThan(distance(at(pixels, edge - 3, edge - 3), left)),
      );
    });
  });

  group('a colour written out', () {
    test('six digits go out and come back', () {
      for (final colour in <int>[0x000000, 0x00C6FB, 0xFFFFFF, 0x1A1A2E]) {
        expect(formatHexColour(colour), matches(r'^#[0-9A-F]{6}$'));
        expect(parseHexColour(formatHexColour(colour)), colour);
      }
    });

    test('the short form and a missing hash are read too', () {
      expect(parseHexColour('#0AF'), 0x00AAFF);
      expect(parseHexColour('00c6fb'), 0x00C6FB);
      expect(parseHexColour('  #00C6FB  '), 0x00C6FB);
    });

    test('anything else is not a colour', () {
      for (final input in <String>[
        '',
        '#',
        '#12',
        '#12345',
        '#1234567',
        'zz',
      ]) {
        expect(parseHexColour(input), isNull, reason: input);
      }
    });
  });

  group('a palette out of nowhere', () {
    test('answers the same way to the same seed', () {
      expect(randomPalette(Random(7), 4), randomPalette(Random(7), 4));
    });

    test('gives as many colours as it is asked for', () {
      final random = Random(11);
      for (var round = 0; round < 40; round++) {
        for (var count = 1; count <= maxPaletteColours; count++) {
          final palette = randomPalette(random, count);
          expect(palette, hasLength(count));
          for (final colour in palette) {
            expect(colour, inInclusiveRange(0, 0xFFFFFF));
          }
        }
      }
    });

    test('what comes back is bright enough to be a mark', () {
      final random = Random(3);
      for (var round = 0; round < 60; round++) {
        for (final colour in randomPalette(random, 3)) {
          final channels = <int>[
            colour >> 16 & 0xFF,
            colour >> 8 & 0xFF,
            colour & 0xFF,
          ];
          expect(channels.reduce(max), greaterThan(100));
          expect(
            channels.reduce(max) - channels.reduce(min),
            greaterThan(40),
            reason: 'a grey is not a palette',
          );
        }
      }
    });

    test('a palette of two or more is one a gradient can be made of', () {
      final random = Random(5);
      for (var count = minPaletteColours; count <= maxPaletteColours; count++) {
        final gradient = IconGradient(randomPalette(random, count));
        expect(gradient.colours, hasLength(count));
      }
    });
  });

  group('tones from one colour', () {
    test('the colour given is the one the palette starts with', () {
      for (final seed in <int>[0x00C6FB, 0x1A1A2E, 0xFFD700]) {
        for (
          var count = minPaletteColours;
          count <= maxPaletteColours;
          count++
        ) {
          final palette = derivedPalette(seed, count);
          expect(palette, hasLength(count));
          expect(palette.first, seed, reason: '$seed into $count');
        }
      }
    });

    test('a dark colour lightens and a light one darkens', () {
      int lightness(int colour) =>
          (colour >> 16 & 0xFF) + (colour >> 8 & 0xFF) + (colour & 0xFF);

      final light = derivedPalette(0xC2E9FB, 3);
      expect(lightness(light.last), lessThan(lightness(light.first)));

      final dark = derivedPalette(0x24243E, 3);
      expect(lightness(dark.last), greaterThan(lightness(dark.first)));
    });

    test('what comes out is a palette a gradient can be made of', () {
      for (var count = minPaletteColours; count <= maxPaletteColours; count++) {
        final gradient = IconGradient(derivedPalette(0x8E2DE2, count));
        expect(gradient.colours, hasLength(count));
        expect(renderGradientField(gradient, 8), hasLength(8 * 8 * 4));
      }
    });
  });
}
