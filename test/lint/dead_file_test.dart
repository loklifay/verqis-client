import 'package:flutter_test/flutter_test.dart';

import 'sources.dart';

/// Generated code counts as a consumer: a notifier is reached through its
/// `*.g.dart`.
const List<String> _roots = <String>[
  'lib',
  'bin',
  'test',
  'tool',
  'integration_test',
  'test_live',
];

const String _classModifiers =
    r'(?:(?:abstract|base|final|sealed|mixin|interface) +)*';

final Map<String, RegExp> _declarations = <String, RegExp>{
  'class': RegExp(
    '^$_classModifiers'
    r'class (\w+)',
    multiLine: true,
  ),
  'enum': RegExp(r'^enum (\w+)', multiLine: true),
  'mixin': RegExp(r'^mixin (?!class)(\w+)', multiLine: true),
  'extension': RegExp(r'^extension (\w+) on', multiLine: true),
  'typedef': RegExp(r'^typedef (\w+)', multiLine: true),
  'value': RegExp(
    r'^(?:const|final) (?:[\w<>,.?]+ +)?(\w+) *=',
    multiLine: true,
  ),
  'getter': RegExp(r'^[\w<>,.?]+ get (\w+)', multiLine: true),
  'function': RegExp(r'^[\w<>,.?]+ (\w+)(?:<[^(]*>)? *\(', multiLine: true),
};

/// The framework calls it, nothing in the sources does.
const Set<String> _entryPoints = <String>{'main'};

final RegExp _identifier = RegExp(r'[A-Za-z_][A-Za-z0-9_]*');

/// An extension is reached by the names of its members, never by its own.
final RegExp _member = RegExp(
  r'^  (?:static +)?(?:[\w<>,.?]+ +)?(?:get +)?(\w+) *[(<=;{]',
  multiLine: true,
);

typedef _Declaration = ({
  String kind,
  String name,
  DartSource source,
  int offset,
});

List<_Declaration> _publicDeclarations(DartSource source) => <_Declaration>[
  for (final MapEntry<String, RegExp> entry in _declarations.entries)
    for (final RegExpMatch match in entry.value.allMatches(source.masked))
      if (!match.group(1)!.startsWith('_') &&
          !_entryPoints.contains(match.group(1)!))
        (
          kind: entry.key,
          name: match.group(1)!,
          source: source,
          offset: match.start,
        ),
];

/// The files each identifier is spelled in, and those it follows a dot in,
/// counted in one pass over the tree.
typedef _Names = ({
  Map<String, Set<String>> spelled,
  Map<String, Set<String>> afterDot,
});

/// One or two dots before a name make a member or a cascade, three a spread.
bool _isMemberAccess(String text, int start) {
  var dots = 0;
  while (start - dots > 0 && text[start - dots - 1] == '.') {
    dots += 1;
  }
  return dots == 1 || dots == 2;
}

_Names _namesIn(Iterable<DartSource> sources) {
  final spelled = <String, Set<String>>{};
  final afterDot = <String, Set<String>>{};
  for (final DartSource source in sources) {
    final String code = codeOf(source.text);
    for (final RegExpMatch match in _identifier.allMatches(code)) {
      final String name = match.group(0)!;
      final Map<String, Set<String>> names = _isMemberAccess(code, match.start)
          ? afterDot
          : spelled;
      names.putIfAbsent(name, () => <String>{}).add(source.path);
    }
  }
  return (spelled: spelled, afterDot: afterDot);
}

final RegExp _typeHead = RegExp(
  r'(?:(?:abstract|base|final|sealed|interface|mixin) +)*'
  r'(class|enum|mixin|extension|typedef) +(\w+)',
);

final RegExp _topLevelStart = RegExp(r'(?!(?:import|export|part|library)\b)\w');

/// The signature of a declaration, from the start of its line to where its
/// body or initializer begins.
typedef _Head = ({int start, String text, bool public, bool holdsMembers});

/// Where the head starting at [start] ends, and where its first parameter list
/// opens. A typedef declares a type after its `=`, which is still signature.
({int end, int? parameters}) _headEnd(
  String masked,
  int start, {
  required bool alias,
}) {
  var depth = 0;
  int? parameters;
  for (var index = start; index < masked.length; index++) {
    final String char = masked[index];
    final bool top = depth == 0;
    switch (char) {
      case '(' || '[' || '<':
        if (char == '(' && top) parameters ??= index;
        depth += 1;
      case ')' || ']' || '>':
        if (depth > 0) depth -= 1;
      case '{' when !top:
        depth += 1;
      case '}' when !top:
        depth -= 1;
      case '=' when masked.startsWith('==', index):
        index += 1;
      case '=' when top && (!alias || masked.startsWith('=>', index)):
        return (end: index, parameters: parameters);
      case '{' || ';' || ',' when top:
        return (end: index, parameters: parameters);
    }
  }
  return (end: masked.length, parameters: parameters);
}

_Head _headAt(String masked, int start, {_Head? owner}) {
  final Match? type = _typeHead.matchAsPrefix(masked, start);
  final bool alias = type?.group(1) == 'typedef';
  final (:int end, :int? parameters) = _headEnd(masked, start, alias: alias);
  final String text = masked.substring(start, end);
  final String name = type != null
      ? (type.group(1) == 'extension' && type.group(2) == 'on'
            ? '_'
            : type.group(2)!)
      : _identifier
                .allMatches(masked.substring(start, parameters ?? end))
                .lastOrNull
                ?.group(0) ??
            '_';
  return (
    start: start,
    text: text,
    public: !name.startsWith('_') && (owner?.public ?? true),
    holdsMembers: type != null && !alias,
  );
}

/// The heads of a file's top-level declarations and of the members of its
/// classes, each with the top-level head it belongs to.
List<({_Head head, _Head owner})> _headsOf(String masked) {
  final heads = <({_Head head, _Head owner})>[];
  _Head? owner;
  var line = 0;
  while (line < masked.length) {
    _Head? head;
    if (_topLevelStart.matchAsPrefix(masked, line) != null) {
      head = owner = _headAt(masked, line);
    } else if (owner != null &&
        owner.holdsMembers &&
        masked.startsWith('  ', line) &&
        _identifier.matchAsPrefix(masked, line + 2) != null) {
      head = _headAt(masked, line + 2, owner: owner);
    }
    if (head != null && owner != null) heads.add((head: head, owner: owner));
    final int from = head == null ? line : head.start + head.text.length;
    final int next = masked.indexOf('\n', from);
    line = next == -1 ? masked.length : next + 1;
  }
  return heads;
}

const Set<String> _types = <String>{'class', 'enum', 'mixin', 'typedef'};

/// A type in the signature of a public declaration of another name has to stay
/// public, however few files spell it — `library_private_types_in_public_api`.
bool _inPublicSignature(_Declaration type) {
  final RegExp name = RegExp('(?<![\\w\$])${type.name}(?![\\w\$])');
  return _headsOf(type.source.masked).any(
    (entry) =>
        entry.head.public &&
        entry.owner.start != type.offset &&
        name.hasMatch(entry.head.text),
  );
}

List<String> _membersOf(_Declaration extension) {
  final String text = extension.source.text;
  final int head = text.indexOf('{', extension.offset);
  if (head == -1) return const <String>[];
  final int end = text.indexOf('\n}', head);
  final String body = text.substring(head, end == -1 ? text.length : end);
  return <String>[
    for (final RegExpMatch match in _member.allMatches(body)) match.group(1)!,
  ];
}

/// Declarations no other file asks for. A file declaring the same name spells
/// its own declaration, not this one.
List<String> _unnamed(List<DartSource> library, List<DartSource> everything) {
  final _Names names = _namesIn(everything);
  final declarations = <_Declaration>[
    for (final DartSource source in library) ..._publicDeclarations(source),
  ];
  final declaredIn = <String, Set<String>>{};
  for (final _Declaration declaration in declarations) {
    declaredIn
        .putIfAbsent(declaration.name, () => <String>{})
        .add(declaration.source.path);
  }
  bool elsewhere(Map<String, Set<String>> files, String name, String own) =>
      (files[name] ?? const <String>{}).any(
        (path) => path != own && !(declaredIn[name]?.contains(path) ?? false),
      );

  final unnamed = <String>[];
  for (final _Declaration declaration in declarations) {
    final String own = declaration.source.path;
    if (elsewhere(names.spelled, declaration.name, own) ||
        elsewhere(names.afterDot, declaration.name, own)) {
      continue;
    }
    if (declaration.kind == 'extension' &&
        _membersOf(declaration)
            .any((member) => elsewhere(names.afterDot, member, own))) {
      continue;
    }
    if (_types.contains(declaration.kind) && _inPublicSignature(declaration)) {
      continue;
    }
    unnamed.add(
      '${declaration.source.at(declaration.offset)} '
      '${declaration.kind} ${declaration.name}',
    );
  }
  return unnamed;
}

void main() {
  test('every public declaration of the library is named outside its file', () {
    final List<DartSource> everything = dartSources(_roots, generated: true);
    final library = <DartSource>[
      for (final DartSource source in everything)
        if (source.path.startsWith('lib/') && !isGenerated(source.path)) source,
    ];
    expect(library, isNotEmpty);
    final unnamed = _unnamed(library, everything);

    expect(
      unnamed,
      isEmpty,
      reason: 'no other file asks for:\n${unnamed.join('\n')}',
    );
  });

  group('the scan', () {
    List<String> unnamedIn(
      Map<String, String> library, [
      Map<String, String> rest = const <String, String>{},
    ]) {
      final declaring = <DartSource>[
        for (final MapEntry<String, String> entry in library.entries)
          DartSource(entry.key, entry.value),
      ];
      return _unnamed(declaring, <DartSource>[
        ...declaring,
        for (final MapEntry<String, String> entry in rest.entries)
          DartSource(entry.key, entry.value),
      ]);
    }

    test('names a class nothing builds', () {
      expect(
        unnamedIn(const <String, String>{
          'lib/data/install/host_status.dart': 'class HostPort {}\n',
        }),
        <String>['lib/data/install/host_status.dart:1 class HostPort'],
      );
    });

    test('names a helper only its own file calls', () {
      expect(
        unnamedIn(const <String, String>{
          'lib/cli/tui/app.dart':
              'int labelColumn(int columns) => columns;\n\n'
              'final int _column = labelColumn(80);\n',
        }),
        <String>['lib/cli/tui/app.dart:1 function labelColumn'],
      );
    });

    test('is content with one use in another file', () {
      expect(
        unnamedIn(
          const <String, String>{
            'lib/cli/tui/app.dart':
                'int labelColumn(int columns) => columns;\n',
          },
          const <String, String>{
            'lib/cli/tui/screen.dart': 'final int width = labelColumn(80);\n',
          },
        ),
        isEmpty,
      );
    });

    test('does not take a file declaring the same name for a use', () {
      expect(
        unnamedIn(const <String, String>{
          'lib/cli/tui/app.dart': 'int labelColumn(int columns) => columns;\n',
          'lib/cli/tui/screen.dart': 'int labelColumn(int columns) => 0;\n',
        }),
        <String>[
          'lib/cli/tui/app.dart:1 function labelColumn',
          'lib/cli/tui/screen.dart:1 function labelColumn',
        ],
      );
    });

    test('keeps a type the signature of a public declaration names', () {
      const String status =
          'class HostPort {}\n\nHostPort portOf(String line) => HostPort();\n';

      expect(
        unnamedIn(
          const <String, String>{'lib/data/install/host_status.dart': status},
          const <String, String>{
            'lib/data/install/host_ports.dart': 'final port = portOf("");\n',
          },
        ),
        isEmpty,
      );
    });

    test('takes neither a private signature nor its own for a use', () {
      expect(
        unnamedIn(const <String, String>{
          'lib/data/install/host_status.dart':
              'class HostPort {\n  HostPort copy() => HostPort();\n}\n\n'
              'HostPort _portOf(String line) => HostPort();\n',
        }),
        <String>['lib/data/install/host_status.dart:1 class HostPort'],
      );
    });

    test('takes generated code for a consumer', () {
      expect(
        unnamedIn(
          const <String, String>{
            'lib/data/geo/geo_sets.dart':
                'Future<void> loadGeoSets() async {}\n',
          },
          const <String, String>{
            'lib/data/geo/geo_sets.g.dart': 'final provider = loadGeoSets;\n',
          },
        ),
        isEmpty,
      );
    });

    test('does not take a line inside a string for a declaration', () {
      const String script = """
String page() => '''
const form = 1;
''';
final used = page();
""";

      expect(
        unnamedIn(const <String, String>{'lib/data/share/page.dart': script}),
        <String>[
          'lib/data/share/page.dart:4 value used',
          'lib/data/share/page.dart:1 function page',
        ],
      );
    });

    test('does not take a mention in a comment for a use', () {
      expect(
        unnamedIn(const <String, String>{
          'lib/cli/tui/app.dart': 'int labelColumn(int columns) => columns;\n',
          'lib/cli/tui/screen.dart': '// labelColumn is what lays this out.\n',
        }),
        <String>['lib/cli/tui/app.dart:1 function labelColumn'],
      );
    });

    test('reads an extension by its members', () {
      const String tokens = '''
extension AppTokens on BuildContext {
  AppColors get colors => AppColors.dark;
}
''';

      expect(
        unnamedIn(
          const <String, String>{'lib/app/theme/tokens.dart': tokens},
          const <String, String>{
            'lib/features/home/home_screen.dart':
                'Color of(BuildContext c) => c.colors.text;',
          },
        ),
        isEmpty,
      );
      expect(
        unnamedIn(const <String, String>{'lib/app/theme/tokens.dart': tokens}),
        <String>['lib/app/theme/tokens.dart:1 extension AppTokens'],
      );
    });

    test('leaves a private declaration alone', () {
      expect(
        unnamedIn(const <String, String>{
          'lib/data/config/awg_settings.dart':
              'bool _isKey(String value) => true;\n',
        }),
        isEmpty,
      );
    });
  });
}
