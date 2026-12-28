import 'package:flutter_test/flutter_test.dart';

import 'sources.dart';

/// A dialog opened past `showAppDialog`, a sheet past `showAppSheet`, or a
/// system picker in place of `showAppDatePicker`, wears none of the modal skins.
const List<String> _names = <String>[
  'showDialog',
  'showModalBottomSheet',
  'showCupertinoDialog',
  'showDatePicker',
  'showTimePicker',
];

final RegExp _raw = RegExp('(?<![\\w\$])(?:${_names.join('|')}) *[<(]');

/// The seam itself opens the sheet it wraps.
const Set<String> _seams = <String>{'lib/shared/widgets/app_sheet.dart'};

List<String> _opens(DartSource source) => [
  if (!_seams.contains(source.path.replaceAll(r'\', '/')))
    for (final RegExpMatch match in source.maskedMatches(_raw, _names))
      '${source.at(match.start)} ${match.group(0)!.trim()}',
];

List<String> _opensIn(String text) => _opens(DartSource('f.dart', text));

void main() {
  test('every modal opens through the skinned seam', () {
    final opens = <String>[
      for (final DartSource source in dartSources(const <String>['lib']))
        ..._opens(source),
    ];

    expect(opens, isEmpty, reason: opens.join('\n'));
  });

  group('the scan', () {
    test('names a dialog and a sheet opened directly', () {
      expect(
        _opensIn('''
showDialog<bool>(context: context, builder: build);
showModalBottomSheet(context: context, builder: build);
'''),
        <String>['f.dart:1 showDialog<', 'f.dart:2 showModalBottomSheet('],
      );
    });

    test('names a system date or time picker', () {
      expect(
        _opensIn('''
showDatePicker(context: context, firstDate: first, lastDate: last);
showTimePicker(context: context, initialTime: now);
'''),
        <String>['f.dart:1 showDatePicker(', 'f.dart:2 showTimePicker('],
      );
    });

    test('leaves the seam and longer names alone', () {
      expect(
        _opensIn('''
showAppDialog<bool>(context: context, builder: build);
showAppDatePicker(context: context, initialDate: day);
_showDialogFor(server);
'''),
        isEmpty,
      );
    });

    test('reads a name inside a comment or a string as text', () {
      expect(
        _opensIn('''
// showDialog( would wear no skin.
const hint = 'showDialog(';
'''),
        isEmpty,
      );
    });
  });
}
