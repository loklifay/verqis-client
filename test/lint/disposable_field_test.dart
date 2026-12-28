import 'package:flutter_test/flutter_test.dart';

import 'sources.dart';

/// `close_sinks` sees the sinks among these and nothing else.
const Set<String> _disposables = <String>{
  'AnimationController',
  'TabController',
  'PageController',
  'ScrollController',
  'TextEditingController',
  'FocusNode',
  'ChangeNotifier',
  'ValueNotifier',
  'TextPainter',
  'StreamController',
  'StreamSubscription',
  'Timer',
  'Ticker',
};

/// A field handed a fresh instance, at its declaration or assigned later in
/// `initState`.
final RegExp _creation = RegExp(
  r'^( *)(?:(static|late|final|var|const) +)?'
  r'(?:[A-Za-z_][\w<>,.? ]*? +)?(_?[A-Za-z]\w*) *(?:\?\?=|=)\s*'
  r'(?:await +)?([A-Za-z_]\w*)(?:<[^;=]*?>)? *(?:\.\w+ *)?\(',
  multiLine: true,
);

/// `listen` names no type at the call site, so the type comes from the call.
final RegExp _listen = RegExp(
  r'^( *)(?:(final|var|late) +)?(?:StreamSubscription[\w<>,.? ]* +)?'
  r'(_?[A-Za-z]\w*) *(?:\?\?=|=)[^;]*?\.listen\(',
  multiLine: true,
);

final RegExp _classHead = RegExp(
  r'^(?:abstract |base |final |sealed |mixin |interface )*class (\w+)([^{]*)\{',
  multiLine: true,
);

final RegExp _typeName = RegExp(r'[A-Za-z_]\w*');

/// [_disposables] and every class of these sources that extends or mixes one of
/// them in, however deep the chain.
Set<String> _disposablesIn(Iterable<DartSource> sources) {
  final found = <String>{..._disposables};
  for (var grew = true; grew;) {
    grew = false;
    for (final DartSource source in sources) {
      for (final RegExpMatch match in _classHead.allMatches(source.text)) {
        final bool inherits = _typeName
            .allMatches(match.group(2)!)
            .any((name) => found.contains(name.group(0)));
        if (inherits && found.add(match.group(1)!)) grew = true;
      }
    }
  }
  return found;
}

/// Declarations that start in the first column, each the head of everything
/// indented under it.
final RegExp _declaration = RegExp(r'^[^\s].*$', multiLine: true);

final RegExp _typeHead = RegExp(
  r'^(?:abstract |base |final |sealed |interface |)'
  r'(?:class|mixin|extension|enum)\b',
);

/// Told apart by the head rather than by indentation: `dart format` indents a
/// member and a local of a top-level function the same.
typedef _Scope = ({bool isType, int start, String text});

List<_Scope> _scopes(String source) {
  final heads = _declaration.allMatches(source).toList();
  return <_Scope>[
    for (int index = 0; index < heads.length; index += 1)
      (
        isType: _typeHead.hasMatch(heads[index].group(0)!),
        start: heads[index].start,
        text: source.substring(
          heads[index].start,
          index + 1 < heads.length ? heads[index + 1].start : source.length,
        ),
      ),
  ];
}

RegExp _memberDeclaration(String name) => RegExp(
  '^  (?! )(?:static |late |final |var )*[A-Za-z_][\\w<>,.? ]*\\b$name *[;=]',
  multiLine: true,
);

/// The release may be cascaded after other calls (`x ..removeListener(y)
/// ..dispose()`), so a run of cascade calls is allowed before it.
RegExp _release(String name) => RegExp(
  '\\b$name\\s*[?!]?\\s*(?:\\.\\.\\w+\\s*\\([^()]*\\)\\s*)*'
  '\\.\\.?\\s*(?:dispose|cancel|close)\\b',
);

List<String> _leaks(DartSource source, Set<String> disposables) {
  final leaked = <String>[];
  for (final _Scope scope in _scopes(source.text)) {
    if (!scope.isType) continue;
    final seen = <String>{};
    void take(RegExpMatch match, String type) {
      final String name = match.group(3)!;
      if (!seen.add(name)) return;
      final bool owned = match.group(2) != null
          ? match.group(1)!.length == 2
          : _memberDeclaration(name).hasMatch(scope.text);
      if (!owned || _release(name).hasMatch(scope.text)) return;
      final int offset = scope.start + match.start + match.group(1)!.length;
      leaked.add('${source.at(offset)} $type $name');
    }

    for (final RegExpMatch match in _creation.allMatches(scope.text)) {
      final String type = match.group(4)!;
      if (disposables.contains(type)) take(match, type);
    }
    for (final RegExpMatch match in _listen.allMatches(scope.text)) {
      take(match, 'StreamSubscription');
    }
  }
  return leaked;
}

List<String> _leaksIn(String text, {Set<String> of = _disposables}) =>
    _leaks(DartSource('fixture.dart', text), of);

void main() {
  test('a field that built its own instance releases it where it lives', () {
    final List<DartSource> library = dartSources(const <String>['lib']);
    final Set<String> disposables = _disposablesIn(library);
    final leaked = <String>[];
    for (final DartSource source in library) {
      leaked.addAll(_leaks(source, disposables));
    }

    expect(leaked, isEmpty, reason: 'nothing releases:\n${leaked.join('\n')}');
  });

  group('the scan', () {
    test('names a controller built and never released', () {
      expect(
        _leaksIn('''
class _FormState extends State<Form> {
  final TextEditingController _name = TextEditingController();

  @override
  Widget build(BuildContext context) => AppTextField(controller: _name);
}
'''),
        <String>['fixture.dart:2 TextEditingController _name'],
      );
    });

    test('is content with a release anywhere in the class', () {
      expect(
        _leaksIn('''
class _FormState extends State<Form> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }
}
'''),
        isEmpty,
      );
    });

    test('is content with a release cascaded after other calls', () {
      expect(
        _leaksIn('''
class _ProbeState extends State<Probe> {
  final TextEditingController _names = TextEditingController();

  @override
  void dispose() {
    _names
      ..removeListener(_onNames)
      ..dispose();
    super.dispose();
  }
}
'''),
        isEmpty,
      );
    });

    test('sees a field assigned away from its declaration', () {
      expect(
        _leaksIn('''
class _HomeState extends State<Home> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(_step, (_) => setState(() {}));
  }
}
'''),
        <String>['fixture.dart:7 Timer _tick'],
      );
    });

    test('sees a subscription taken from a stream', () {
      expect(
        _leaksIn('''
class Statistics extends Notifier<int> {
  StreamSubscription<int>? _counts;

  void follow(Stream<int> counts) {
    _counts = counts.listen((count) => state = count);
  }
}
'''),
        <String>['fixture.dart:5 StreamSubscription _counts'],
      );
    });

    test('takes a release through `ref.onDispose` for one', () {
      expect(
        _leaksIn('''
class Statistics extends Notifier<int> {
  StreamSubscription<int>? _counts;

  void follow(Stream<int> counts, Ref ref) {
    _counts = counts.listen((count) => state = count);
    ref.onDispose(() => _counts?.cancel());
  }
}
'''),
        isEmpty,
      );
    });

    test('reads the two classes of a file apart', () {
      expect(
        _leaksIn('''
class Duration extends Notifier<int> {
  Timer? _timer;

  void start() {
    _timer = Timer.periodic(_step, (_) => state += 1);
    ref.onDispose(() => _timer?.cancel());
  }
}

class Deadline extends Notifier<int> {
  Timer? _timer;

  void start() {
    _timer = Timer.periodic(_step, (_) => state -= 1);
  }
}
'''),
        <String>['fixture.dart:14 Timer _timer'],
      );
    });

    test('leaves a controller the widget was handed alone', () {
      expect(
        _leaksIn('''
class AppTextField extends StatefulWidget {
  const AppTextField({required this.controller, super.key});

  final TextEditingController? controller;
}
'''),
        isEmpty,
      );
    });

    test('leaves a local of a method alone', () {
      expect(
        _leaksIn('''
class Terminal {
  Stream<int> presses() {
    late final StreamController<int> presses;
    presses = StreamController<int>(onListen: () {});
    return presses.stream;
  }
}
'''),
        isEmpty,
      );
    });

    test('leaves a local of a top-level function alone', () {
      expect(
        _leaksIn('''
Future<void> forget() async {
  final Timer timer = Timer(_grace, () {});
  await _done;
}
'''),
        isEmpty,
      );
    });
  });

  group('a notifier written here', () {
    const String feed = '''
class TunnelFeed extends ChangeNotifier {
  void push(int received) => notifyListeners();
}
''';

    test('is read out of the declarations, chain and all', () {
      final Set<String> disposables = _disposablesIn(<DartSource>[
        DartSource('lib/data/tunnel/tunnel_feed.dart', feed),
        DartSource(
          'lib/data/tunnel/counted_feed.dart',
          'class CountedFeed extends TunnelFeed {}',
        ),
      ]);

      expect(disposables, containsAll(<String>['TunnelFeed', 'CountedFeed']));
    });

    test('is owned exactly as a controller is', () {
      final Set<String> disposables = _disposablesIn(<DartSource>[
        DartSource('lib/data/tunnel/tunnel_feed.dart', feed),
      ]);

      expect(
        _leaksIn('''
class _HomeState extends State<Home> {
  final TunnelFeed _feed = TunnelFeed();
}
''', of: disposables),
        <String>['fixture.dart:2 TunnelFeed _feed'],
      );
      expect(
        _leaksIn('''
class _HomeState extends State<Home> {
  final TunnelFeed _feed = TunnelFeed();

  @override
  void dispose() {
    _feed.dispose();
    super.dispose();
  }
}
''', of: disposables),
        isEmpty,
      );
    });
  });
}
