import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/settings/haze_look.dart';

void main() {
  group('a haze look', () {
    test('a preset is recognised by its numbers alone', () {
      for (final preset in [
        HazePreset.live,
        HazePreset.vivid,
        HazePreset.pulse,
      ]) {
        expect(preset.look?.preset, preset);
      }
    });

    test('a slider moved off a preset makes the haze one\'s own', () {
      expect(liveHaze.copyWith(swirl: 0.51).preset, HazePreset.own);
    });

    test('every number stays between 0 and 1', () {
      final look = liveHaze.copyWith(speed: 3, pulse: -1);

      expect(look.speed, 1);
      expect(look.pulse, 0);
    });
  });
}
