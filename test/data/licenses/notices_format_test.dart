import 'package:verqis_client/data/licenses/notices_format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('components that share a licence share an entry', () {
    final rendered = renderNotices(<String, Set<String>>{
      'MIT text': <String>{'b', 'a'},
    });

    expect(rendered, startsWith('a\nb\n\nMIT text\n'));
    expect(rendered.trimRight(), endsWith(noticesSeparator));
  });

  test('the application is written before everything it ships with', () {
    final rendered = renderNotices(<String, Set<String>>{
      'MIT text': <String>{'aaa'},
      'GPL text': <String>{applicationComponent},
    });

    expect(
      rendered.indexOf(applicationComponent),
      lessThan(rendered.indexOf('aaa')),
    );
  });

  test('the rest is ordered by name, whatever case it is written in', () {
    final rendered = renderNotices(<String, Set<String>>{
      'first': <String>{'Zulu'},
      'second': <String>{'alpha'},
    });

    expect(rendered.indexOf('alpha'), lessThan(rendered.indexOf('Zulu')));
  });

  test('a shorter run of dashes does not end an entry', () {
    final notices = parseNotices(
      renderNotices(<String, Set<String>>{
        'first\n${''.padRight(27, '-')}\nsecond': <String>{'one'},
      }),
    );

    expect(notices, hasLength(1));
    expect(notices.single.text, contains('second'));
  });

  test('an entry without a licence text is skipped rather than fatal', () {
    expect(
      parseNotices('a component and nothing else\n$noticesSeparator\n'),
      isEmpty,
    );
  });

  test('what the generator writes is what the application parses', () {
    final rendered = renderNotices(<String, Set<String>>{
      'GPL text': <String>{applicationComponent, 'Server scripts'},
      'MIT text': <String>{'github.com/example/module v1.2.3'},
    });

    final notices = parseNotices(rendered);

    expect(notices, hasLength(2));
    expect(notices.first.components, <String>[
      applicationComponent,
      'Server scripts',
    ]);
    expect(notices.first.text, 'GPL text');
    expect(notices.last.components.single, 'github.com/example/module v1.2.3');
  });
}
