// Writes `lib/l10n/app_localizations*.dart`, plain messages as a table per locale.
//
//   dart run tool/gen_l10n.dart [--check]

import 'dart:convert';
import 'dart:io';

import 'gen_android_strings.dart' show androidResourceName;
import 'script_support.dart';

const String _arbDirectory = 'lib/l10n';

const String _assetDirectory = 'assets/l10n';

const String _codeLocale = 'en';

const List<String> _options = <String>[
  '--template-arb-file=app_en.arb',
  '--output-localization-file=app_localizations.dart',
  '--output-class=AppLocalizations',
  '--no-nullable-getter',
  '--format',
];

Future<void> main(List<String> arguments) async {
  final check = switch (arguments) {
    [] => false,
    ['--check'] => true,
    _ => fail('Usage: dart run tool/gen_l10n.dart [--check]'),
  };

  await withScratch('verqis_l10n_', (scratch) async {
    final arbs = Directory('${scratch.path}/arb')..createSync();
    for (final file in Directory(_arbDirectory).listSync().whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (!name.endsWith('.arb')) continue;
      File('${arbs.path}/$name')
          .writeAsStringSync(withoutAndroidKeys(file.readAsStringSync()));
    }
    await runOrThrow('flutter', <String>[
      'gen-l10n',
      '--arb-dir=${arbs.absolute.path}',
      ..._options,
      '--output-dir=${scratch.absolute.path}',
    ], runInShell: true);
    final generated = <String, String>{
      for (final file in _outputs(scratch))
        file.uri.pathSegments.last: file.readAsStringSync().replaceFirst(
          RegExp(
            r"^/// import '[^']*/app_localizations\.dart';$",
            multiLine: true,
          ),
          "/// import 'l10n/app_localizations.dart';",
        ),
    };
    final Map<String, String> tabulated;
    try {
      tabulated = tabulate(generated);
    } on FormatException catch (error) {
      throw ScriptFailure('${error.message}\nRead what gen-l10n changed.');
    }
    final formatted = Directory('${scratch.path}/out')..createSync();
    tabulated.forEach(
      (path, source) =>
          File('${formatted.path}/${_flat(path)}').writeAsStringSync(source),
    );
    await runOrThrow('dart', <String>[
      'format',
      formatted.absolute.path,
    ], runInShell: true);

    final wanted = <String, String>{
      for (final path in tabulated.keys)
        path: File('${formatted.path}/${_flat(path)}').readAsStringSync(),
    };
    final present = <String, String>{
      for (final file in _outputs(Directory(_arbDirectory)))
        '$_arbDirectory/${file.uri.pathSegments.last}': file.readAsStringSync(),
      if (Directory(_assetDirectory).existsSync())
        for (final file in Directory(
          _assetDirectory,
        ).listSync().whereType<File>())
          '$_assetDirectory/${file.uri.pathSegments.last}': file
              .readAsStringSync(),
    };
    final drift = <String>[
      for (final name in {...wanted.keys, ...present.keys})
        if (wanted[name] != present[name]) name,
    ]..sort();

    if (check) {
      if (drift.isEmpty) return;
      describeDrift(
        drift,
        wanted: wanted,
        present: present,
      ).forEach(stdout.writeln);
      throw const ScriptFailure('Run `dart run tool/gen_l10n.dart`.');
    }
    for (final path in drift) {
      final file = File(path);
      switch (wanted[path]) {
        case final String source:
          file.parent.createSync(recursive: true);
          file.writeAsStringSync(source);
        case null:
          file.deleteSync();
      }
    }
    stdout.writeln(
      drift.isEmpty ? 'Up to date.' : 'Wrote ${drift.length} files.',
    );
  });
}

String withoutAndroidKeys(String arb) => jsonEncode({
  for (final MapEntry(:key, :value)
      in (jsonDecode(arb) as Map<String, Object?>).entries)
    if (androidResourceName(key.replaceFirst('@', '')) == null) key: value,
});

/// One line per file, `<path>: <kind>`, the form the gate reads.
List<String> describeDrift(
  List<String> drift, {
  required Map<String, String> wanted,
  required Map<String, String> present,
}) => [
  for (final path in drift)
    '$path: ${switch ((wanted[path], present[path])) {
      (_, null) => 'missing',
      (null, _) => 'orphaned',
      _ => 'stale',
    }}',
];

Iterable<File> _outputs(Directory directory) =>
    directory.listSync().whereType<File>().where(
      (file) => RegExp(r'app_localizations\w*\.dart$').hasMatch(file.path),
    );

const String _base = 'app_localizations.dart';

final RegExp _abstractGetter = RegExp(
  r'^  String get (\w+);$',
  multiLine: true,
);

const String _literal = r"""(?:'(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*")""";

final RegExp _plainOverride = RegExp(
  '\\n  @override\\n  String get (\\w+) =>\\s*((?:$_literal\\s*)+);\\n',
);

final RegExp _abstractMethod = RegExp(
  r'^  String (\w+)\(([^)]*)\);$',
  multiLine: true,
);

/// A body that computes anything first, as plurals and formats do, never matches.
final RegExp _interpolatedOverride = RegExp(
  '\\n  @override\\n  String (\\w+)\\(([^)]*)\\) \\{\\n'
  '    return ((?:$_literal\\s*)+);\\n  \\}\\n',
);

final RegExp _localeClass = RegExp(
  r'class (AppLocalizations\w+) extends AppLocalizations \{\n'
  r"  \1\(\[String locale = '([\w]+)'\]\) : super\(locale\);",
);

/// A message that computes anything in some locale stays a method of each
/// locale's class.
Map<String, String> tabulate(Map<String, String> files) {
  final base = files[_base];
  if (base == null) throw FormatException('gen-l10n wrote no $_base');
  final keys = [
    for (final match in _abstractGetter.allMatches(base)) match[1]!,
  ];
  final index = {for (final (position, key) in keys.indexed) key: position};

  final templates = <String, Map<String, List<Object>>>{
    for (final MapEntry(key: name, value: source) in files.entries)
      if (name != _base)
        name: {
          for (final match in _interpolatedOverride.allMatches(source))
            match[1]!: decodeTemplate(match[3]!, _parameters(match[2]!)),
        },
  };
  final templated = [
    for (final match in _abstractMethod.allMatches(base))
      if (templates.values.every((locale) => locale.containsKey(match[1])))
        match[1]!,
  ];
  final templateIndex = {
    for (final (position, key) in templated.indexed) key: position,
  };

  final result = <String, String>{};
  final assetClasses = <String, String>{};
  String? codeClass;
  for (final MapEntry(key: name, value: source) in files.entries) {
    if (name == _base) continue;
    final table = List<String?>.filled(keys.length, null);
    var rewritten = source.replaceAllMapped(_plainOverride, (match) {
      final position = index[match[1]];
      if (position == null) {
        throw FormatException('$name overrides ${match[1]}, not in $_base');
      }
      table[position] = match[2]!.trim();
      return '\n';
    });
    rewritten = rewritten.replaceAllMapped(
      _interpolatedOverride,
      (match) => templateIndex.containsKey(match[1]) ? '\n' : match[0]!,
    );
    final missing = [
      for (final (position, value) in table.indexed)
        if (value == null) keys[position],
    ];
    if (missing.isNotEmpty) {
      throw FormatException(
        '$name has no plain literal for ${missing.take(5).join(', ')}',
      );
    }
    final constructor = _localeClass.firstMatch(rewritten);
    if (constructor == null) {
      throw FormatException('$name: the locale class is not where expected');
    }
    final [className!, locale!] = constructor.groups([1, 2]);
    final inCode = locale == _codeLocale;
    rewritten = rewritten.replaceRange(
      constructor.start,
      constructor.end,
      'class $className extends AppLocalizations {\n'
      '${inCode ? "  $className([String locale = '$locale'])" : "  $className(MessageTable messages, [String locale = '$locale'])"}'
      ' : super(locale, ${inCode ? 'englishMessages' : 'messages'});',
    );
    rewritten = _replaceOnce(
      rewritten,
      "import 'app_localizations.dart';\n",
      "import 'app_localizations.dart';\nimport 'string_tables.dart';\n",
    );
    final literals = table.whereType<String>();
    final patterns = [for (final key in templated) templates[name]![key]!];
    if (inCode) {
      codeClass = className;
      result['$_arbDirectory/$name'] =
          '$rewritten\nconst MessageTable englishMessages = MessageTable(<String>[\n'
          '${[for (final value in literals) '  $value,\n'].join()}], <List<Object>>[\n'
          '${[for (final pieces in patterns) '  <Object>[${pieces.map(_dartLiteral).join(', ')}],\n'].join()}]);\n';
    } else {
      assetClasses[locale] = className;
      result['$_arbDirectory/$name'] = rewritten;
      result['$_assetDirectory/app_$locale.json'] =
          '{"strings":${_jsonLines(literals.map(decodeLiterals))},\n'
          '"templates":${_jsonLines(patterns)}}\n';
    }
  }
  if (codeClass == null) {
    throw FormatException('gen-l10n wrote no class for $_codeLocale');
  }

  var tabulatedBase = _replaceOnce(
    base,
    '  AppLocalizations(String locale)\n',
    '  AppLocalizations(String locale, this._messages)\n',
  );
  tabulatedBase = _replaceOnce(
    tabulatedBase,
    '  final String localeName;\n',
    '  final String localeName;\n\n'
        '  final MessageTable _messages;\n\n'
        "  @pragma('vm:never-inline')\n"
        '  String _text(int index) => _messages.strings[index];\n\n'
        "  @pragma('vm:never-inline')\n"
        '  String _filled(int index, List<Object> arguments) =>\n'
        '      fillTemplate(_messages.templates[index], arguments);\n',
  );
  tabulatedBase = _replaceOnce(
    tabulatedBase,
    '\n// ignore_for_file: type=lint\n',
    "import 'string_tables.dart';\n\n// ignore_for_file: type=lint\n",
  );
  tabulatedBase = _replaceOnce(
    tabulatedBase,
    '    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));\n',
    '    return loadAppLocalizations(locale);\n',
  );
  for (final MapEntry(key: locale, value: className) in assetClasses.entries) {
    tabulatedBase = _replaceOnce(
      tabulatedBase,
      '      return $className();\n',
      '      return withStringTable<AppLocalizations>(\n'
          "        '$locale',\n"
          '        $className.new,\n'
          '        $codeClass.new,\n'
          '      );\n',
    );
  }
  tabulatedBase = tabulatedBase
      .replaceAllMapped(
        _abstractGetter,
        (match) =>
            '  $_inlined\n'
            '  String get ${match[1]} => _text(${index[match[1]]});',
      )
      .replaceAllMapped(
        _abstractMethod,
        (match) => switch (templateIndex[match[1]]) {
          null => match[0]!,
          final position =>
            '  $_inlined\n'
                '  String ${match[1]}(${match[2]}) => _filled($position, '
                '<Object>[${_parameters(match[2]!).join(', ')}]);',
        },
      );
  result['$_arbDirectory/$_base'] =
      '$tabulatedBase\n'
      '/// Reads the locale\'s table first, unless it is in code or read already.\n'
      'Future<AppLocalizations> loadAppLocalizations(Locale locale) {\n'
      "  final reading = locale.languageCode == '$_codeLocale'\n"
      '      ? null\n'
      '      : readStringTable(locale.languageCode, like: englishMessages);\n'
      '  if (reading == null) {\n'
      '    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));\n'
      '  }\n'
      '  return reading.then((_) => lookupAppLocalizations(locale));\n'
      '}\n';
  return result;
}

const String _inlined = "@pragma('vm:prefer-inline')";

List<String> _parameters(String declaration) => [
  for (final parameter in declaration.split(','))
    if (parameter.trim() case final String trimmed when trimmed.isNotEmpty)
      trimmed.split(' ').last,
];

/// JSON escapes are valid in a Dart literal, where `$` needs one more.
String _dartLiteral(Object piece) => jsonEncode(piece).replaceAll(r'$', r'\$');

String _jsonLines(Iterable<Object> entries) =>
    '[\n${entries.map(jsonEncode).join(',\n')}\n]';

final RegExp _oneLiteral = RegExp(_literal);

final RegExp _interpolation = RegExp(r'\$(?:(\w+)|\{(\w+)\})');

String decodeLiterals(String source) => decodeTemplate(source, const []).join();

List<Object> decodeTemplate(String source, List<String> parameters) {
  final pieces = <Object>[];
  final buffer = StringBuffer();
  void closeText() {
    if (buffer.isNotEmpty) pieces.add(buffer.toString());
    buffer.clear();
  }

  for (final match in _oneLiteral.allMatches(source)) {
    final literal = match[0]!;
    final body = literal.substring(1, literal.length - 1);
    for (var at = 0; at < body.length; at++) {
      final char = body[at];
      if (char == r'$') {
        final match = _interpolation.matchAsPrefix(body, at);
        final position = parameters.indexOf(match?[1] ?? match?[2] ?? '');
        if (match == null || position < 0) {
          throw FormatException('Interpolates more than a parameter', source);
        }
        closeText();
        pieces.add(position);
        at = match.end - 1;
        continue;
      }
      if (char != r'\') {
        buffer.write(char);
        continue;
      }
      final escaped = body[++at];
      switch (escaped) {
        case 'n':
          buffer.write('\n');
        case 'r':
          buffer.write('\r');
        case 't':
          buffer.write('\t');
        case 'b':
          buffer.write('\b');
        case 'f':
          buffer.write('\f');
        case 'v':
          buffer.write('\v');
        case 'x':
          buffer.writeCharCode(
            int.parse(body.substring(at + 1, at + 3), radix: 16),
          );
          at += 2;
        case 'u' when body[at + 1] == '{':
          final end = body.indexOf('}', at);
          buffer.writeCharCode(
            int.parse(body.substring(at + 2, end), radix: 16),
          );
          at = end;
        case 'u':
          buffer.writeCharCode(
            int.parse(body.substring(at + 1, at + 5), radix: 16),
          );
          at += 4;
        default:
          buffer.write(escaped);
      }
    }
  }
  closeText();
  return pieces;
}

String _flat(String path) => path.replaceAll('/', '__');

String _replaceOnce(String source, String from, String to) {
  if (from.allMatches(source).length != 1) {
    throw FormatException('$_base no longer contains, once:\n$from');
  }
  return source.replaceFirst(from, to);
}
