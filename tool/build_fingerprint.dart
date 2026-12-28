// What a native artifact was built from, and why it has to be built again.

import 'dart:convert';
import 'dart:io';

import 'fetch_common.dart' show sha256Of;

/// Bumped whenever what an input means changes.
const int recordSchema = 1;

final class BuildInputs {
  const BuildInputs({
    required this.toolchain,
    required this.modules,
    required this.files,
  });

  final Map<String, String> toolchain;

  /// The module cache is addressed by content, so the version is the input.
  final Map<String, String> modules;

  final Map<String, String> files;

  int get count => toolchain.length + modules.length + files.length;
}

final class BuildRecord {
  const BuildRecord({required this.inputs, required this.output});

  final BuildInputs inputs;

  final String output;

  String encode() =>
      const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        'schema': recordSchema,
        'output': output,
        'toolchain': _sorted(inputs.toolchain),
        'modules': _sorted(inputs.modules),
        'files': _sorted(inputs.files),
      });

  /// Null when [text] is not a record this version writes.
  static BuildRecord? decode(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map<String, Object?> || json['schema'] != recordSchema) {
      return null;
    }
    final Object? output = json['output'];
    final Map<String, String>? toolchain = _strings(json['toolchain']);
    final Map<String, String>? modules = _strings(json['modules']);
    final Map<String, String>? files = _strings(json['files']);
    if (output is! String ||
        toolchain == null ||
        modules == null ||
        files == null) {
      return null;
    }
    return BuildRecord(
      inputs: BuildInputs(toolchain: toolchain, modules: modules, files: files),
      output: output,
    );
  }
}

/// Empty when the artifact is up to date. [recorded] and [output] are null when
/// absent.
List<String> staleReasons({
  required BuildInputs current,
  required String? recorded,
  required String? output,
  required String target,
}) {
  if (output == null) return <String>['$target is not there'];
  if (recorded == null) {
    return <String>['nothing records what $target was built from'];
  }
  final BuildRecord? record = BuildRecord.decode(recorded);
  if (record == null) {
    return <String>[
      'the record of $target was written by another version of the build',
    ];
  }
  if (record.output != output) {
    return <String>['$target is not the artifact the last bind wrote'];
  }
  return changesBetween(record.inputs, current);
}

List<String> changesBetween(BuildInputs before, BuildInputs after) => <String>[
  for (final String name in _names(before.toolchain, after.toolchain))
    if (before.toolchain[name] != after.toolchain[name])
      '$name: ${before.toolchain[name] ?? 'none'} → '
          '${after.toolchain[name] ?? 'none'}',
  for (final String path in _names(before.modules, after.modules))
    if (!before.modules.containsKey(path))
      '$path ${after.modules[path]} joined the graph'
    else if (!after.modules.containsKey(path))
      '$path left the graph'
    else if (before.modules[path] != after.modules[path])
      '$path ${before.modules[path]} → ${after.modules[path]}',
  for (final String path in _names(before.files, after.files))
    if (!before.files.containsKey(path))
      'added $path'
    else if (!after.files.containsKey(path))
      'removed $path'
    else if (before.files[path] != after.files[path])
      'changed $path',
];

List<String> summarize(List<String> reasons, {int limit = 8}) =>
    reasons.length <= limit
    ? reasons
    : <String>[...reasons.take(limit), '… and ${reasons.length - limit} more'];

final class GraphModule {
  const GraphModule({
    required this.path,
    required this.version,
    required this.main,
    required this.replacePath,
    required this.replaceVersion,
    required this.directory,
  });

  final String path;
  final String version;

  final bool main;

  final String replacePath;
  final String replaceVersion;
  final String directory;

  bool get fromDirectory =>
      main || (replacePath.isNotEmpty && replaceVersion.isEmpty);

  String get resolved => replacePath.isEmpty
      ? version
      : '$version => $replacePath $replaceVersion';
}

/// Six fields whether the module is replaced or not, so lines split the same.
const String moduleListFormat =
    '{{.Path}}\t{{.Version}}\t{{.Main}}\t'
    '{{with .Replace}}{{.Path}}\t{{.Version}}{{else}}\t{{end}}\t{{.Dir}}';

List<GraphModule> parseModuleList(String output) => <GraphModule>[
  for (final String line in const LineSplitter().convert(output))
    if (line.split('\t') case <String>[
      final String path,
      final String version,
      final String main,
      final String replacePath,
      final String replaceVersion,
      final String directory,
    ])
      GraphModule(
        path: path,
        version: version,
        main: main == 'true',
        replacePath: replacePath,
        replaceVersion: replaceVersion,
        directory: directory,
      ),
];

/// Any extension counts: `//go:embed` takes any file and gomobile packs
/// `assets/`.
Future<Map<String, String>> moduleFiles(
  Directory module, {
  required Directory root,
}) async {
  final Map<String, String> files = <String, String>{};
  final List<Directory> pending = <Directory>[module];
  while (pending.isNotEmpty) {
    final Directory directory = pending.removeLast();
    for (final FileSystemEntity entity in directory.listSync(
      followLinks: false,
    )) {
      final String name = entity.path.split(RegExp(r'[\\/]')).last;
      if (name.startsWith('.') || name.startsWith('_')) continue;
      if (entity is Directory) {
        if (name == 'testdata') continue;
        if (File('${entity.path}/go.mod').existsSync()) continue;
        pending.add(entity);
      } else if (entity is File && !name.endsWith('_test.go')) {
        files[inputPath(entity.path, root: root)] = await sha256Of(
          entity.readAsBytesSync(),
        );
      }
    }
  }
  return files;
}

/// `go list` mixes both slashes in one path.
String inputPath(String path, {required Directory root}) {
  final String normalized = _forward(File(path).absolute.path);
  final String base = '${_forward(root.absolute.path)}/';
  final bool inside = Platform.isWindows
      ? normalized.toLowerCase().startsWith(base.toLowerCase())
      : normalized.startsWith(base);
  return inside ? normalized.substring(base.length) : normalized;
}

Future<String?> digestOf(File file) async =>
    file.existsSync() ? sha256Of(file.readAsBytesSync()) : null;

String _forward(String path) => path.replaceAll(r'\', '/');

List<String> _names(Map<String, String> one, Map<String, String> two) =>
    <String>{...one.keys, ...two.keys}.toList()..sort();

Map<String, String> _sorted(Map<String, String> map) => <String, String>{
  for (final String key in map.keys.toList()..sort()) key: map[key] ?? '',
};

Map<String, String>? _strings(Object? json) {
  if (json is! Map<String, Object?>) return null;
  final Map<String, String> strings = <String, String>{};
  for (final MapEntry<String, Object?> entry in json.entries) {
    final Object? value = entry.value;
    if (value is! String) return null;
    strings[entry.key] = value;
  }
  return strings;
}
