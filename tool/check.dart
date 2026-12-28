// The gate: everything that has to be true before a change is finished.
//
//   dart run tool/check.dart [--only <step,...> | --skip <step,...>]
//       [--require <step,...>]

import 'dart:async';
import 'dart:io';

import 'build_engines.dart' show enginesArtifact;
import 'release_lanes.dart';
import 'script_support.dart';

class Step {
  const Step(
    this.name,
    this.executable,
    this.arguments, {
    this.needs = const <String>[],
    this.after = const <String>[],
    this.directory,
    this.missing,
  });

  final String name;
  final String executable;
  final List<String> arguments;

  final String? directory;

  /// What this machine lacks for the step, or null when it can run.
  final String? Function()? missing;

  /// Waited on, and the step is skipped when one of them failed.
  final List<String> needs;

  /// Waited on whatever came of them.
  final List<String> after;
}

final List<Step> steps = <Step>[
  // `build/` holds Gradle paths past 260 characters, so `.` is not formatted.
  Step('format', 'dart', <String>[
    'format',
    '--output=none',
    '--set-exit-if-changed',
    'lib',
    'bin',
    'test',
    'tool',
    'integration_test',
    'test_live',
  ]),
  // The fork's tests import dev dependencies the app's `pub get` never resolves.
  Step('ssh fork packages', 'dart', <String>[
    'tool/nested_packages.dart',
    'packages/dartssh2',
  ]),
  Step('qr reader packages', 'dart', <String>[
    'tool/nested_packages.dart',
    'packages/zxing_qr',
  ]),
  Step('crypto fork packages', 'dart', <String>[
    'tool/nested_packages.dart',
    'packages/pointycastle',
  ]),
  // `flutter analyze` skips analyzer plugins such as `riverpod_lint`.
  Step(
    'analyze',
    'dart',
    <String>['--suppress-analytics', 'analyze', '--fatal-infos'],
    after: <String>[
      'ssh fork packages',
      'qr reader packages',
      'crypto fork packages',
    ],
  ),
  Step('tests', 'dart', <String>['tool/test_shards.dart']),
  Step(
    'ssh fork tests',
    'dart',
    <String>['test'],
    directory: 'packages/dartssh2',
    needs: <String>['ssh fork packages'],
  ),
  Step(
    'crypto fork tests',
    'dart',
    <String>['test'],
    directory: 'packages/pointycastle',
    needs: <String>['crypto fork packages'],
  ),
  Step(
    'qr reader tests',
    'dart',
    <String>['test'],
    directory: 'packages/zxing_qr',
    needs: <String>['qr reader packages'],
  ),
  Step(
    'coverage',
    'dart',
    <String>['tool/check_coverage.dart'],
    needs: <String>['tests'],
  ),
  Step('codegen', 'dart', <String>['tool/check_codegen.dart']),
  // The AOT compiler crashed on a `final` assigned in a switch case and captured.
  Step(
    'aot app',
    'flutter',
    <String>[
      'assemble',
      '-dTargetPlatform=android-arm64',
      '-dBuildMode=release',
      '-dTargetFile=lib/main.dart',
      '--output=build/aot-check',
      'android_aot_bundle_release_android-arm64',
    ],
    after: <String>['tests'],
    missing: _androidSdkMissing,
  ),
  Step(
    'aot windows',
    'flutter',
    <String>[
      'assemble',
      '-dTargetPlatform=windows-x64',
      '-dBuildMode=release',
      '-dTargetFile=lib/main.dart',
      '--output=build/aot-check-windows',
      'release_bundle_windows-x64_assets',
    ],
    after: <String>['tests', 'aot app'],
    missing: () => Platform.isWindows ? null : 'not Windows',
  ),
  Step('aot console', 'dart', <String>[
    'tool/compile_console.dart',
    '--output',
    'build/aot-check-cli/verqis',
  ]),
  Step('licences', 'dart', <String>['tool/build_licenses.dart', '--check']),
  Step('icons', 'dart', <String>['tool/generate_lucide_icons.dart', '--check']),
  Step('xray registry', 'dart', <String>['tool/xray_registry.dart', '--check']),
  Step(
    'xray server contract',
    'go',
    <String>[...goTest, './...'],
    directory: 'tool/xray_server_contract',
    after: <String>['tests'],
    missing: _goMissing,
  ),
  Step(
    'xray client contract',
    'go',
    <String>[...goTest, './...'],
    directory: 'tool/xray_client_contract',
    after: <String>['tests'],
    missing: _goMissing,
  ),
  // Its device tests wait three seconds for a packet, too short beside the shards.
  Step(
    'awg engine patch',
    'dart',
    <String>['tool/awg_engine_patch.dart', '--check'],
    after: <String>['tests'],
    missing: _goMissing,
  ),
  Step(
    'xray core patch',
    'dart',
    <String>['tool/xray_sources.dart', '--check'],
    after: <String>['tests'],
    missing: _goMissing,
  ),
  Step('version', 'dart', <String>['tool/gen_version.dart', '--check']),
  Step('console strings', 'dart', <String>[
    'tool/gen_cli_l10n.dart',
    '--check',
  ]),
  Step('app strings', 'dart', <String>['tool/gen_l10n.dart', '--check']),
  Step('android strings', 'dart', <String>[
    'tool/gen_android_strings.dart',
    '--check',
  ]),
  Step('platform channels', 'dart', <String>[
    'tool/gen_pigeons.dart',
    '--check',
  ]),
  Step('internal references', 'dart', <String>[
    'tool/internal_references.dart',
  ]),
  Step(
    'android',
    // Native separators: cmd.exe took `/gradlew.bat` for a switch.
    File(Platform.isWindows ? 'android/gradlew.bat' : 'android/gradlew')
        .absolute
        .uri
        .toFilePath(),
    <String>['--console=plain', 'verqisLint', 'verqisTest', '--continue'],
    directory: 'android',
    // Not beside the tests: the Gradle daemon plus four shards ran out of memory.
    after: <String>['tests'],
    missing: _androidMissing,
  ),
  Step(
    'native library',
    'dart',
    <String>['tool/check_native_library.dart'],
    missing: () =>
        File(enginesArtifact).existsSync() ? null : 'no $enginesArtifact',
  ),
];

/// The steps [arguments] name, all without any, or null for invalid arguments.
List<Step>? selectSteps(List<Step> all, List<String> arguments) {
  if (arguments.isEmpty) return all;
  if (arguments case [final flag, final list]
      when flag == '--only' || flag == '--skip') {
    final names = list.split(',').map((name) => name.trim()).toSet();
    final known = all.map((step) => step.name).toSet();
    if (names.isEmpty || !known.containsAll(names)) return null;
    return <Step>[
      for (final Step step in all)
        if (names.contains(step.name) == (flag == '--only')) step,
    ];
  }
  return null;
}

typedef Request = ({List<Step> chosen, List<String> required});

/// Null when [arguments] are invalid. A misspelt `--require` is kept, so it
/// fails the run.
Request? parseArguments(List<Step> all, List<String> arguments) {
  final selection = <String>[...arguments];
  var required = const <String>[];
  final flag = selection.indexOf('--require');
  if (flag >= 0) {
    if (flag + 1 == selection.length) return null;
    required = <String>[
      for (final name in selection[flag + 1].split(',')) name.trim(),
    ];
    if (required.contains('')) return null;
    selection.removeRange(flag, flag + 2);
  }
  final chosen = selectSteps(all, selection);
  return chosen == null ? null : (chosen: chosen, required: required);
}

typedef GateResult = ({List<String> failed, Map<String, String> skipped});

List<String> unmetRequirements(
  List<String> required, {
  required List<Step> all,
  required List<Step> chosen,
  required Map<String, String> skipped,
}) => <String>[
  for (final name in required)
    if (!all.any((step) => step.name == name))
      '$name: no such step'
    else if (!chosen.any((step) => step.name == name))
      '$name: not chosen'
    else if (skipped[name] case final reason?)
      '$name: skipped, $reason',
];

String? _androidMissing() => File(enginesArtifact).existsSync()
    ? _androidSdkMissing()
    : 'no $enginesArtifact';

String? _goMissing() {
  final String path =
      Platform.environment['PATH'] ?? Platform.environment['Path'] ?? '';
  final String name = Platform.isWindows ? 'go.exe' : 'go';
  final bool found = path
      .split(Platform.isWindows ? ';' : ':')
      .any((directory) => File('$directory/$name').existsSync());
  return found ? null : 'no Go';
}

String? _androidSdkMissing() {
  final Map<String, String> environment = Platform.environment;
  if (environment['ANDROID_HOME'] != null ||
      environment['ANDROID_SDK_ROOT'] != null) {
    return null;
  }
  final File local = File('android/local.properties');
  if (local.existsSync() && local.readAsStringSync().contains('sdk.dir=')) {
    return null;
  }
  return 'no Android SDK';
}

/// The steps of [all] left out count as passed for those that wait on them.
Future<GateResult> runSteps(
  List<Step> all, {
  required List<Step> chosen,
  void Function(String line)? write,
}) async {
  final void Function(String line) say = write ?? stdout.writeln;
  final failed = <String>[];
  final skipped = <String, String>{};
  final passed = <String, Completer<bool>>{
    for (final Step step in all)
      step.name: chosen.contains(step)
          ? Completer<bool>()
          : (Completer<bool>()..complete(true)),
  };

  Completer<bool> doneOf(String name) =>
      passed[name] ?? (throw StateError('No step is named $name.'));

  // One script at a time: side by side they would crowd out the analyzer.
  var dartRuns = Future<void>.value();

  Future<void> check(Step step) async {
    final broken = <String>[
      for (final String name in step.needs)
        if (!await doneOf(name).future) name,
    ];
    for (final String name in step.after) {
      await doneOf(name).future;
    }
    final String? reason = broken.isNotEmpty
        ? '${broken.first} ${skipped.containsKey(broken.first) ? 'skipped' : 'failed'}'
        : step.missing?.call();
    if (reason != null) {
      say('→ ${step.name}: skipped, $reason');
      if (marksPhases) say(endMark(_phaseOf(step), PhaseOutcome.skip));
      skipped[step.name] = reason;
      doneOf(step.name).complete(false);
      return;
    }
    final lines = <String>[];
    final lane = Lane(
      _phaseOf(step),
      write: marksPhases ? say : lines.add,
      prefixed: false,
    );
    var ok = true;
    final released = Completer<void>();
    final bundles =
        step.executable == 'dart' &&
        (step.arguments.firstOrNull ?? '').startsWith('tool/') &&
        step.directory == null;
    final Future<void> turn = bundles ? dartRuns : Future<void>.value();
    if (bundles) dartRuns = released.future;
    try {
      await turn;
      await lane.phase(
        _phaseOf(step),
        () => lane.run(
          step.executable,
          step.arguments,
          directory: step.directory,
          runInShell: true,
        ),
      );
    } on Object catch (error) {
      if (error is! LaneFailure) lane.say('$error');
      ok = false;
      failed.add(step.name);
    } finally {
      released.complete();
    }
    lines.forEach(say);
    doneOf(step.name).complete(ok);
  }

  await Future.wait(<Future<void>>[
    for (final Step step in chosen) check(step),
  ]);
  return (failed: failed, skipped: skipped);
}

Future<void> main(List<String> arguments) async {
  final Request? request = parseArguments(steps, arguments);
  if (request == null) {
    stderr.writeln(
      'Usage: dart run tool/check.dart [--only <step,…> | --skip <step,…>] '
      '[--require <step,…>]\n'
      'Steps: ${steps.map((step) => step.name).join(', ')}',
    );
    exit(1);
  }
  if (!File('pubspec.yaml').existsSync()) {
    stderr.writeln('Run this from the project root.');
    exit(1);
  }
  final (:List<Step> chosen, :List<String> required) = request;

  // A step `--skip` names is planned as skipped: the record must not vouch for it.
  final declined = arguments.contains('--skip')
      ? <Step>[
          for (final Step step in steps)
            if (!chosen.contains(step)) step,
        ]
      : const <Step>[];
  await planPhases(<String, String>{
    for (final Step step in <Step>[...chosen, ...declined])
      _phaseOf(step): step.name,
  });
  if (marksPhases) {
    for (final Step step in declined) {
      stdout.writeln(endMark(_phaseOf(step), PhaseOutcome.skip));
    }
  }
  final (:List<String> failed, :Map<String, String> skipped) = await runSteps(
    steps,
    chosen: chosen,
  );
  final unmet = unmetRequirements(
    required,
    all: steps,
    chosen: chosen,
    skipped: skipped,
  );

  if (failed.isEmpty && unmet.isEmpty) {
    final String summary = skipped.isEmpty
        ? 'All ${chosen.length} checks passed.'
        : '${chosen.length - skipped.length} checks passed, skipped: '
              '${skipped.keys.join(', ')}.';
    stdout.writeln('\n$summary');
    return;
  }
  stderr.writeln();
  if (failed.isNotEmpty) stderr.writeln('Failed: ${failed.join(', ')}');
  if (skipped.isNotEmpty) {
    stderr.writeln('Skipped: ${skipped.keys.join(', ')}');
  }
  if (unmet.isNotEmpty) {
    stderr.writeln('Required and not run:\n  ${unmet.join('\n  ')}');
  }
  exit(1);
}

String _phaseOf(Step step) => 'gate.${step.name.replaceAll(' ', '-')}';
