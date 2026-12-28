// A Go runtime on CLOCK_BOOTTIME, laid over the toolchain with `-overlay`: the
// monotonic clock stands still in sleep and stretches amneziawg-go's timers.
//
//   dart run tool/go_runtime_clock.dart --arch amd64 --into <dir>

import 'dart:convert';
import 'dart:io';

import 'fetch_common.dart' show sha256Of;
import 'script_support.dart';

/// arm and arm64 name the clock by a constant, amd64 loads a literal.
enum ClockSpelling { named, literal }

typedef ClockSource = ({String path, ClockSpelling spelling, int loads});

/// Only amd64 has a `time.now` of its own beside `nanotime1`.
const Map<String, List<ClockSource>> clockSources = <String, List<ClockSource>>{
  'arm': <ClockSource>[
    (
      path: 'src/runtime/sys_linux_arm.s',
      spelling: ClockSpelling.named,
      loads: 1,
    ),
  ],
  'arm64': <ClockSource>[
    (
      path: 'src/runtime/sys_linux_arm64.s',
      spelling: ClockSpelling.named,
      loads: 1,
    ),
  ],
  'amd64': <ClockSource>[
    (
      path: 'src/runtime/sys_linux_amd64.s',
      spelling: ClockSpelling.literal,
      loads: 1,
    ),
    (
      path: 'src/runtime/time_linux_amd64.s',
      spelling: ClockSpelling.literal,
      loads: 2,
    ),
  ],
};

const List<String> androidArchitectures = <String>['arm', 'arm64'];

final RegExp _monotonicDefinition = RegExp(
  r'^#define[ \t]+CLOCK_MONOTONIC[ \t]+1[ \t]*$',
  multiLine: true,
);
const String _monotonicLoad = r'$CLOCK_MONOTONIC';

final RegExp _monotonicLiteral = RegExp(
  r'MOVL([ \t]+)\$1, DI([ \t]*)// CLOCK_MONOTONIC',
);

/// Throws [FormatException] unless the clock appears exactly as often as
/// expected.
String boottimeSource(String source, ClockSource clock) {
  final String name = clock.path.split('/').last;
  final String patched = switch (clock.spelling) {
    ClockSpelling.named => _namedBoottime(source, name),
    ClockSpelling.literal => _literalBoottime(source, name, clock.loads),
  };
  if (patched.contains('CLOCK_MONOTONIC')) {
    throw FormatException('$name still names CLOCK_MONOTONIC after the patch.');
  }
  return patched;
}

String _namedBoottime(String source, String name) {
  final int definitions = _monotonicDefinition.allMatches(source).length;
  final int loads = _monotonicLoad.allMatches(source).length;
  if (definitions != 1 || loads != 1) {
    throw FormatException(
      '$name defines CLOCK_MONOTONIC $definitions times and loads it $loads '
      'times, expected once each. Read the runtime before raising Go.',
    );
  }
  return source
      .replaceFirst(_monotonicDefinition, '#define CLOCK_BOOTTIME 7')
      .replaceFirst(_monotonicLoad, r'$CLOCK_BOOTTIME');
}

String _literalBoottime(String source, String name, int expected) {
  final int loads = _monotonicLiteral.allMatches(source).length;
  if (loads != expected) {
    throw FormatException(
      '$name loads CLOCK_MONOTONIC $loads times, expected $expected. Read the '
      'runtime before raising Go.',
    );
  }
  return source.replaceAllMapped(
    _monotonicLiteral,
    (match) => 'MOVL${match[1]}\$7, DI${match[2]}// CLOCK_BOOTTIME',
  );
}

/// The overlay's own path moves with the work root, the digest does not.
typedef ClockOverlay = ({File file, String digest});

Future<ClockOverlay> writeClockOverlay({
  required String go,
  required Map<String, String> environment,
  required Directory into,
  required List<String> architectures,
}) async {
  final ProcessResult result = await Process.run(go, const <String>[
    'env',
    'GOROOT',
  ], environment: environment);
  if (result.exitCode != 0) {
    fail('go env GOROOT failed:\n${result.stderr}');
  }
  final String root = (result.stdout as String).trim();

  await into.create(recursive: true);
  final Map<String, String> replace = <String, String>{};
  final List<int> patchedBytes = <int>[];
  for (final String architecture in architectures) {
    final List<ClockSource>? sources = clockSources[architecture];
    if (sources == null) {
      fail(
        'No clock patch for $architecture; known: '
        '${clockSources.keys.join(', ')}.',
      );
    }
    for (final ClockSource source in sources) {
      final File original = File('$root/${source.path}');
      if (!original.existsSync()) {
        fail(
          '${original.path} is missing; the layout of the Go runtime changed.',
        );
      }
      final String patched;
      try {
        patched = boottimeSource(original.readAsStringSync(), source);
      } on FormatException catch (error) {
        fail(error.message);
      }
      final File copy = File('${into.path}/${source.path.split('/').last}');
      copy.writeAsStringSync(patched);
      replace[_slashed(original.absolute.path)] = _slashed(copy.absolute.path);
      patchedBytes.addAll(utf8.encode(patched));
    }
  }

  final File overlay = File('${into.path}/overlay.json');
  overlay.writeAsStringSync(jsonEncode(<String, Object>{'Replace': replace}));
  if (overlay.absolute.path.contains(' ')) {
    fail(
      '${overlay.absolute.path} has a space, and GOFLAGS splits on spaces. '
      'Build from a path without one.',
    );
  }
  return (file: overlay, digest: await sha256Of(patchedBytes));
}

String withClockOverlay(String? existing, File overlay) {
  final String flags = existing?.trim() ?? '';
  if (flags.contains('-overlay')) {
    fail(
      'GOFLAGS already carries an overlay ($flags); two cannot be combined.',
    );
  }
  final String ours = '-overlay=${_slashed(overlay.absolute.path)}';
  return flags.isEmpty ? ours : '$flags $ours';
}

String _slashed(String path) => path.replaceAll(r'\', '/');

Future<void> main(List<String> arguments) async {
  String? architecture;
  String? into;
  for (var index = 0; index + 1 < arguments.length; index += 2) {
    switch (arguments[index]) {
      case '--arch':
        architecture = arguments[index + 1];
      case '--into':
        into = arguments[index + 1];
    }
  }
  if (architecture == null || into == null || arguments.length != 4) {
    fail(
      'Usage: dart run tool/go_runtime_clock.dart --arch <GOARCH> --into <dir>',
    );
  }
  await writeClockOverlay(
    go: 'go',
    environment: Platform.environment,
    into: Directory(into),
    architectures: <String>[architecture],
  );
}
