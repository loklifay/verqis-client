import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import '../../tool/check.dart';

void main() {
  /// The arguments of every `tool/check.dart` run of a workflow.
  List<List<String>> gates(String workflow) {
    final document = loadYaml(
      File('.github/workflows/$workflow').readAsStringSync(),
    );
    return <List<String>>[
      if (document case {'jobs': final YamlMap jobs})
        for (final job in jobs.values)
          if (job case {'steps': final YamlList steps})
            for (final step in steps)
              if (step case {'run': final String command})
                for (final match in RegExp(
                  r"tool/check\.dart((?: +--\w+ +(?:'[^']*'|\w+))*)",
                ).allMatches(command))
                  [
                    for (final argument in RegExp(
                      r"--\w+|'([^']*)'|\w+",
                    ).allMatches(match[1] ?? ''))
                      argument[1] ?? argument[0] ?? '',
                  ],
    ];
  }

  /// The steps that may skip themselves there unnoticed.
  Set<String> unguarded(String workflow) => <String>{
    for (final arguments in gates(workflow))
      if (parseArguments(steps, arguments) case (
        :final chosen,
        :final required,
      )) ...{
        for (final step in chosen)
          if (step.missing != null && !required.contains(step.name)) step.name,
      } else
        'invalid: $arguments',
  };

  test('CI requires every step that can skip itself', () {
    expect(gates('check.yml'), hasLength(3));
    expect(unguarded('check.yml'), {'aot windows'});

    expect(gates('full.yml'), hasLength(2));
    expect(unguarded('full.yml'), isEmpty);
  });

  test('the full check leaves only the tests to its shards', () {
    final chosen = <String>{
      for (final arguments in gates('full.yml'))
        ...?parseArguments(steps, arguments)?.chosen.map((step) => step.name),
    };

    expect(steps.map((step) => step.name).toSet().difference(chosen), {
      'tests',
      'coverage',
    });
  });

  test(
    'a release job that reads a secret of its own runs in the environment',
    () {
      final document = loadYaml(
        File('.github/workflows/release.yml').readAsStringSync(),
      );
      final outside = <String>[
        if (document case {'jobs': final YamlMap jobs})
          for (final MapEntry(key: name, value: job) in jobs.entries)
            if (RegExp(r'secrets\.(?!SIBLINGS_TOKEN)\w+').hasMatch('$job') &&
                (job is! YamlMap || job['environment'] != 'release'))
              '$name',
      ];
      expect('$document', contains('secrets.VERQIS_UPDATE_KEY'));
      expect(outside, isEmpty);
    },
  );

  group('the builds of a release', () {
    final builds = <Map<String, Object?>>[
      if (jsonDecode(File('.github/builds.json').readAsStringSync())
          case final List<Object?> entries)
        for (final entry in entries)
          if (entry case final Map<String, Object?> build) build,
    ];

    test('are the ones the button offers one by one', () {
      final document = loadYaml(
        File('.github/workflows/release.yml').readAsStringSync(),
      );
      final offered = <Object?>[
        if (document case {
          'on': {
            'workflow_dispatch': {
              'inputs': {'build': {'options': final YamlList options}},
            },
          },
        })
          ...options,
      ];

      expect(offered, ['all', for (final build in builds) build['name']]);
    });

    test('for Linux run on a machine of their architecture', () {
      final runners = <Object?, Object?>{
        for (final build in builds)
          if (build['half'] == 'linux') build['arch']: build['runner'],
      };

      expect(runners.keys, unorderedEquals(['x64', 'arm64']));
      expect(runners['x64'], isNot(endsWith('-arm')));
      expect(runners['arm64'], endsWith('-arm'));
    });
  });

  test('the verdict of the full check waits for every other job', () {
    final document = loadYaml(
      File('.github/workflows/full.yml').readAsStringSync(),
    );
    if (document case {
      'jobs':
          YamlMap(keys: final names) &&
          {'gate': {'needs': final YamlList needs, 'steps': final steps}},
    }) {
      final others = names.where((name) => name != 'gate');
      expect(needs, unorderedEquals(others));
      expect(
        '$steps',
        contains("'${List.filled(others.length, 'success').join(' ')}'"),
      );
    } else {
      fail('full.yml has no gate');
    }
  });
}
