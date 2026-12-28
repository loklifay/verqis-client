import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'sources.dart';

/// The console command enters the same three lower layers the window does, and
/// `package:flutter` does not exist in it.
const String _console = 'bin/verqis.dart';

const List<String> _widgetRoots = <String>[
  'lib/app',
  'lib/features',
  'lib/shared',
];

const Set<String> _channels = <String>{
  'MethodChannel',
  'OptionalMethodChannel',
  'EventChannel',
  'BasicMessageChannel',
};

final RegExp _import = RegExp(
  r"^(?:import|export)\s+'([^']+)'",
  multiLine: true,
);

const String _ownPackage = 'package:verqis_client/';

bool _isFramework(String spec) =>
    spec.startsWith('package:flutter/') || spec == 'dart:ui';

/// The package's own files are named both ways, and the entry point names them
/// the long way.
bool _isOutside(String spec) =>
    !spec.startsWith(_ownPackage) &&
    (spec.startsWith('package:') || spec.startsWith('dart:'));

/// Where [spec], written in [from], points inside this package.
String _resolve(String from, String spec) {
  if (spec.startsWith(_ownPackage)) {
    return 'lib/${spec.substring(_ownPackage.length)}';
  }
  final segments = <String>[
    ...from.split('/')..removeLast(),
    ...spec.split('/'),
  ];
  final resolved = <String>[];
  for (final String segment in segments) {
    if (segment == '.') continue;
    if (segment == '..') {
      resolved.removeLast();
      continue;
    }
    resolved.add(segment);
  }
  return resolved.join('/');
}

/// The way from the entry point to each framework import and missing file: the
/// compiler blames a framework file, never the one of ours that pulled it in.
typedef _Reach = ({
  List<String> framework,
  List<String> missing,
  Set<String> visited,
});

_Reach _reach(String entry, String? Function(String path) read) {
  final framework = <String>[];
  final missing = <String>[];
  final visited = <String>{};

  void walk(List<String> chain) {
    final String path = chain.last;
    if (!visited.add(path)) return;
    final String? text = read(path);
    if (text == null) {
      missing.add(chain.join(' → '));
      return;
    }
    for (final RegExpMatch match in _import.allMatches(text)) {
      final String spec = match.group(1)!;
      if (_isFramework(spec)) {
        framework.add(<String>[...chain, spec].join(' → '));
        continue;
      }
      if (_isOutside(spec)) continue;
      walk(<String>[...chain, _resolve(path, spec)]);
    }
  }

  walk(<String>[entry]);
  return (framework: framework, missing: missing, visited: visited);
}

String? _fromDisk(String path) {
  final file = File(path);
  return file.existsSync() ? file.readAsStringSync() : null;
}

List<String> _channelsNamed(DartSource source) => <String>[
  for (final String channel in _channels)
    for (final RegExpMatch match in RegExp(
      '\\b$channel\\b',
    ).allMatches(source.text))
      '${source.at(match.start)} $channel',
];

void main() {
  group('the console binary', () {
    final _Reach reached = _reach(_console, _fromDisk);

    test('reaches the library and every file it names', () {
      expect(reached.visited.length, greaterThan(50));
      expect(reached.missing, isEmpty, reason: reached.missing.join('\n'));
    });

    test('pulls in no part of the framework', () {
      expect(
        reached.framework,
        isEmpty,
        reason: 'the framework is reached by:\n${reached.framework.join('\n')}',
      );
    });
  });

  test('no widget names a platform channel', () {
    final named = <String>[
      for (final DartSource source in dartSources(_widgetRoots))
        ..._channelsNamed(source),
    ];

    expect(named, isEmpty, reason: named.join('\n'));
  });

  group('the walk', () {
    _Reach reachOf(Map<String, String> graph) =>
        _reach(_console, (path) => graph[path]);

    test('names the whole way to the framework, not its last step', () {
      final _Reach reached = reachOf(const <String, String>{
        _console: "import '../lib/cli/runner.dart';",
        'lib/cli/runner.dart': "import 'screens/servers.dart';",
        'lib/cli/screens/servers.dart':
            "import '../../data/storage/window_icon.dart';",
        'lib/data/storage/window_icon.dart':
            "import 'package:flutter/painting.dart';",
      });

      expect(reached.framework, <String>[
        'bin/verqis.dart → lib/cli/runner.dart → lib/cli/screens/servers.dart'
            ' → lib/data/storage/window_icon.dart'
            ' → package:flutter/painting.dart',
      ]);
    });

    test('leaves a file nothing reaches alone', () {
      final _Reach reached = reachOf(const <String, String>{
        _console: "import 'package:verqis_client/cli/runner.dart';",
        'lib/cli/runner.dart': "import 'dart:io';",
        'lib/features/home/home_screen.dart':
            "import 'package:flutter/material.dart';",
      });

      expect(reached.framework, isEmpty);
      expect(reached.visited, <String>{_console, 'lib/cli/runner.dart'});
    });

    test('ends on a circle of imports', () {
      final _Reach reached = reachOf(const <String, String>{
        _console: "import '../lib/cli/runner.dart';",
        'lib/cli/runner.dart': "import 'workspace.dart';",
        'lib/cli/workspace.dart': "import 'runner.dart';",
      });

      expect(reached.missing, isEmpty);
      expect(reached.visited.length, 3);
    });

    test('says which named file is not there', () {
      final _Reach reached = reachOf(const <String, String>{
        _console: "import '../lib/cli/runner.dart';",
        'lib/cli/runner.dart': "import 'gone.dart';",
      });

      expect(reached.missing, <String>[
        'bin/verqis.dart → lib/cli/runner.dart → lib/cli/gone.dart',
      ]);
    });
  });

  test('the channel scan names a channel opened in a widget', () {
    final source = DartSource('lib/features/home/home_screen.dart', '''
class _HomeState extends State<HomeScreen> {
  final EventChannel _statuses = const EventChannel('verqis/status');
}
''');

    expect(_channelsNamed(source), <String>[
      'lib/features/home/home_screen.dart:2 EventChannel',
      'lib/features/home/home_screen.dart:2 EventChannel',
    ]);
  });
}
