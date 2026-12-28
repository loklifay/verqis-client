import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/build_fingerprint.dart';

const String target = 'android/libEngines/libengines.aar';

BuildInputs inputs({
  Map<String, String> toolchain = const <String, String>{
    'go': 'go version go1.26.8 windows/amd64',
    'ndk': '28.2.13676358',
  },
  Map<String, String> modules = const <String, String>{
    'golang.org/x/net': 'v0.40.0',
  },
  Map<String, String> files = const <String, String>{
    'android/awgrouter/router.go': 'aa',
    'android/awgrouter/go.sum': 'bb',
  },
}) => BuildInputs(toolchain: toolchain, modules: modules, files: files);

String recordOf(BuildInputs built, {String output = 'artifact'}) =>
    BuildRecord(inputs: built, output: output).encode();

void main() {
  group('whether the artifact is stale', () {
    test('an artifact whose inputs match its record is not', () {
      expect(
        staleReasons(
          current: inputs(),
          recorded: recordOf(inputs()),
          output: 'artifact',
          target: target,
        ),
        isEmpty,
      );
    });

    test('a missing artifact is, whatever the record says', () {
      expect(
        staleReasons(
          current: inputs(),
          recorded: recordOf(inputs()),
          output: null,
          target: target,
        ),
        <String>['$target is not there'],
      );
    });

    test('an artifact nothing records is', () {
      expect(
        staleReasons(
          current: inputs(),
          recorded: null,
          output: 'artifact',
          target: target,
        ),
        <String>['nothing records what $target was built from'],
      );
    });

    test('a record this version does not write is not a match', () {
      expect(
        staleReasons(
          current: inputs(),
          recorded: recordOf(inputs())
              .replaceFirst('"schema": 1', '"schema": 0'),
          output: 'artifact',
          target: target,
        ),
        <String>[
          'the record of $target was written by another version of the build',
        ],
      );
      expect(
        staleReasons(
          current: inputs(),
          recorded: 'not json',
          output: 'artifact',
          target: target,
        ),
        hasLength(1),
      );
    });

    test('an artifact replaced since the bind is', () {
      expect(
        staleReasons(
          current: inputs(),
          recorded: recordOf(inputs()),
          output: 'another artifact',
          target: target,
        ),
        <String>['$target is not the artifact the last bind wrote'],
      );
    });
  });

  group('what moved', () {
    test('a file is named by its path', () {
      expect(
        changesBetween(
          inputs(),
          inputs(
            files: const <String, String>{
              'android/awgrouter/router.go': 'aa',
              'android/awgrouter/go.sum': 'cc',
              'android/awgrouter/probe.go': 'dd',
            },
          ),
        ),
        <String>[
          'changed android/awgrouter/go.sum',
          'added android/awgrouter/probe.go',
        ],
      );
      expect(
        changesBetween(
          inputs(),
          inputs(
            files: const <String, String>{'android/awgrouter/go.sum': 'bb'},
          ),
        ),
        <String>['removed android/awgrouter/router.go'],
      );
    });

    test('a module says which version it moved from and to', () {
      expect(
        changesBetween(
          inputs(),
          inputs(
            modules: const <String, String>{
              'golang.org/x/net': 'v0.41.0',
              'golang.org/x/sys': 'v0.30.0',
            },
          ),
        ),
        <String>[
          'golang.org/x/net v0.40.0 → v0.41.0',
          'golang.org/x/sys v0.30.0 joined the graph',
        ],
      );
      expect(
        changesBetween(inputs(), inputs(modules: const <String, String>{})),
        <String>['golang.org/x/net left the graph'],
      );
    });

    test('the toolchain says what it was and what it is', () {
      expect(
        changesBetween(
          inputs(),
          inputs(
            toolchain: const <String, String>{
              'go': 'go version go1.26.8 windows/amd64',
              'ndk': '29.0.14206865',
              'javac': 'javac 25.0.2',
            },
          ),
        ),
        <String>[
          'javac: none → javac 25.0.2',
          'ndk: 28.2.13676358 → 29.0.14206865',
        ],
      );
    });

    test('the inputs survive the record they are written into', () {
      final BuildRecord? read = BuildRecord.decode(recordOf(inputs()));

      expect(read?.output, 'artifact');
      expect(
        read == null ? null : changesBetween(inputs(), read.inputs),
        <String>[],
      );
    });

    test('more reasons than fit are counted rather than dropped', () {
      final List<String> reasons = <String>[
        for (int index = 0; index < 11; index++) 'changed $index.go',
      ];

      expect(summarize(reasons, limit: 3), <String>[
        'changed 0.go',
        'changed 1.go',
        'changed 2.go',
        '… and 8 more',
      ]);
      expect(summarize(reasons.take(3).toList(), limit: 3), hasLength(3));
    });
  });

  /// Recorded from `go list -m -f moduleListFormat all` in `build/engines`.
  test('the graph tells a module in a directory from one in the cache', () {
    const String output =
        'verqis-awg-router\t\ttrue\t\t\tY:\\verqis-client\\android\\awgrouter\n'
        'github.com/livekit/protocol\tv1.50.1\tfalse\t'
        'Y:/verqis-client/build/engines/livekit-protocol-v1.50.1\t\t'
        'Y:/verqis-client/build/engines/livekit-protocol-v1.50.1\n'
        'verqis.local/enginecommon\tv0.0.0\tfalse\t..\\..\\android\\enginecommon'
        '\t\tY:\\verqis-client\\android\\enginecommon\n'
        'golang.org/x/net\tv0.40.0\tfalse\t\t\tC:\\go\\pkg\\mod\\golang.org\\x\\net@v0.40.0\n'
        'example.com/old\tv1.0.0\tfalse\texample.com/new\tv1.2.0\t\n';

    final List<GraphModule> graph = parseModuleList(output);

    expect(
      graph
          .where((GraphModule module) => module.fromDirectory)
          .map((GraphModule module) => module.path),
      <String>[
        'verqis-awg-router',
        'github.com/livekit/protocol',
        'verqis.local/enginecommon',
      ],
    );
    expect(
      graph
          .where((GraphModule module) => !module.fromDirectory)
          .map((GraphModule module) => '${module.path} ${module.resolved}'),
      <String>[
        'golang.org/x/net v0.40.0',
        'example.com/old v1.0.0 => example.com/new v1.2.0',
      ],
    );
  });

  group('the files of a module', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('fingerprint'));

    tearDown(() => root.deleteSync(recursive: true));

    void write(String path, [String content = 'package x']) =>
        File('${root.path}/$path')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(content);

    Future<Map<String, String>> filesOf(String module) =>
        moduleFiles(Directory('${root.path}/$module'), root: root);

    test('leave out what the go tool ignores and other modules', () async {
      write('engine/go.mod', 'module engine');
      write('engine/router.go');
      write('engine/router_test.go');
      write('engine/assets/geo/geoip.dat', 'table');
      write('engine/.patched-from', 'marker');
      write('engine/_draft/draft.go');
      write('engine/testdata/case.go');
      write('engine/nested/go.mod', 'module nested');
      write('engine/nested/nested.go');

      expect((await filesOf('engine')).keys.toSet(), <String>{
        'engine/go.mod',
        'engine/router.go',
        'engine/assets/geo/geoip.dat',
      });
    });

    test('change digest when their content does', () async {
      write('engine/router.go', 'package one');
      final Map<String, String> before = await filesOf('engine');
      write('engine/router.go', 'package two');

      expect(
        (await filesOf('engine'))['engine/router.go'],
        isNot(before['engine/router.go']),
      );
    });

    /// `go list` gives one path with both kinds of slash.
    test('are named relative to the project whatever the slashes', () {
      final String inside = '${root.path}\\engine/router.go';

      expect(inputPath(inside, root: root), 'engine/router.go');
      expect(
        inputPath('${root.parent.path}/elsewhere.go', root: root),
        endsWith('/elsewhere.go'),
      );
    });
  });
}
