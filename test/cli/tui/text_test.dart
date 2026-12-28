import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/tui/text.dart';

void main() {
  group('how wide a string is', () {
    test('latin takes a column a letter', () {
      expect(displayWidth('Home'), 4);
    });

    test('a Chinese character takes two', () {
      expect(displayWidth('服务器'), 6);
    });

    test('a mark takes none of its own', () {
      expect(displayWidth('é'), 1);
      // The same letter written as `e` plus a combining accent.
      expect(displayWidth('é'), 1);
    });
  });

  group('padding', () {
    test('a short line is filled out to the width', () {
      expect(pad('Home', 8), 'Home    ');
    });

    test('a wide line is filled by columns and not by characters', () {
      expect(pad('服务', 6), '服务  ');
    });

    test('a line that does not fit is cut', () {
      expect(displayWidth(pad('a very long line indeed', 8)), 8);
    });
  });

  group('cutting', () {
    test('what fits comes back whole', () {
      expect(truncate('Home', 8), 'Home');
    });

    test('what does not fit says so', () {
      expect(truncate('abcdefgh', 4), 'abc…');
    });

    test('a wide character is not cut in half', () {
      expect(truncate('服务器', 5), '服务…');
    });

    test('no room at all is an empty line', () {
      expect(truncate('Home', 0), '');
    });
  });

  group('styling and layout together', () {
    test('styling leaves the text alone', () {
      expect(green('Home'), contains('Home'));
      expect(dim('Home'), contains('Home'));
    });

    test('an escape sequence takes no column', () {
      expect(displayWidth(dim('Home')), 4);
      expect(displayWidth('${green('Up')} · ${dim('now')}'), 8);
    });

    test('a styled line is padded by what it shows', () {
      expect(displayWidth(pad(dim('Home'), 10)), 10);
    });

    test('cutting a styled line keeps the styling whole', () {
      final cut = truncate(dim('abcdefgh'), 4);

      expect(cut, startsWith('\x1b[2m'));
      expect(displayWidth(cut), 4);
    });

    test('a highlight survives the styling inside it', () {
      final line = reverse('Home ${dim('203.0.113.10')}');

      expect(line, startsWith('\x1b[7m'));
      expect(line, contains('\x1b[0m\x1b[7m'));
      expect(line, endsWith('\x1b[0m'));
    });
  });
}
