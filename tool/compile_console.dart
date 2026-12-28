// Compiles the console command, `bin/verqis.dart`, into one executable.
//
//   dart tool/compile_console.dart --output <file> [--arch <x64|arm64>]

import 'dart:convert';
import 'dart:io';

import 'script_support.dart';

const String _entry = 'bin/verqis.dart';

/// The compiler takes the packages from the directory of the file it compiles.
const String _root = 'build/console';

Future<void> main(List<String> arguments) async {
  final (String output, String? architecture) = switch (arguments) {
    ['--output', final String output] => (output, null),
    ['--output', final String output, '--arch', final String architecture] => (
      output,
      architecture,
    ),
    _ => fail(
      'Usage: dart tool/compile_console.dart --output <file> '
      '[--arch <x64|arm64>]',
    ),
  };
  final File packages = File('.dart_tool/package_config.json');
  if (!packages.existsSync()) {
    fail('No ${packages.path}: run `flutter pub get` in the project root.');
  }
  File('$_root/.dart_tool/package_config.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(packagesWithoutHooks(packages));
  final File entry = File('$_root/verqis.dart')
    ..writeAsStringSync("export '${File(_entry).absolute.uri}';\n");
  File(output).parent.createSync(recursive: true);
  await run('dart', <String>[
    'compile',
    'exe',
    if (architecture != null) ...<String>[
      '--target-os',
      Platform.operatingSystem,
      '--target-arch',
      architecture,
    ],
    '--output',
    output,
    entry.path,
  ]);
}

/// Code that imports a package with a build hook does not compile.
String packagesWithoutHooks(File file) {
  final Object? config = jsonDecode(file.readAsStringSync());
  if (config case <String, Object?>{'packages': final List<Object?> packages}) {
    return jsonEncode(<String, Object?>{
      ...config,
      'packages': <Object?>[
        for (final Object? package in packages)
          if (package case <String, Object?>{'rootUri': final String root})
            if (file.absolute.uri.resolve(root) case final Uri directory
                when !_hasHook(Directory.fromUri(directory)))
              <String, Object?>{...package, 'rootUri': '$directory'},
      ],
    });
  }
  fail('${file.path} is not a package config.');
}

bool _hasHook(Directory package) => <String>[
  'build',
  'link',
].any((String name) => File('${package.path}/hook/$name.dart').existsSync());
