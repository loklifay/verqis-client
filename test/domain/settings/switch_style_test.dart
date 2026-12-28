import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/settings/switch_style.dart';

void main() {
  group('a thin track', () {
    final thin = SwitchLook.labelledPreset.copyWith(
      track: SwitchTrack.thin,
      filled: false,
      thumb: SwitchThumb.half,
    );

    test('draws the fill, a knob and no marks on itself', () {
      expect(
        thin.drawn,
        SwitchLook(
          shape: thin.shape,
          track: SwitchTrack.thin,
          filled: true,
          marks: SwitchMarks.none,
          thumb: SwitchThumb.knob,
          glow: false,
        ),
      );
      expect(thin.drawsFillChoice, isFalse);
      expect(thin.drawsThumbChoice, isFalse);
      expect(thin.allows(SwitchMarks.track), isFalse);
    });

    test('keeps marks on the thumb', () {
      final marked = thin.copyWith(marks: SwitchMarks.crossCheck);
      expect(marked.drawn.marks, SwitchMarks.crossCheck);
    });

    test('gives back what it ruled out once the track is regular again', () {
      final regular = thin.copyWith(track: SwitchTrack.regular);
      expect(regular.drawn, regular);
      expect(regular.drawn.marks, SwitchMarks.track);
      expect(regular.drawn.thumb, SwitchThumb.half);
    });
  });

  group('a half-width thumb', () {
    final half = SwitchLook.segmentsPreset;

    test('is drawn and offered with O and I on the track', () {
      expect(half.drawn.thumb, SwitchThumb.half);
      expect(half.drawsThumbChoice, isTrue);
    });

    test('waits, stored, while the marks are anything else', () {
      for (final marks in [
        SwitchMarks.none,
        SwitchMarks.ringBar,
        SwitchMarks.crossCheck,
      ]) {
        final other = half.copyWith(marks: marks);
        expect(other.drawn.thumb, SwitchThumb.knob, reason: '$marks');
        expect(other.drawsThumbChoice, isFalse, reason: '$marks');
        expect(other.thumb, SwitchThumb.half, reason: '$marks');
      }
    });
  });
}
