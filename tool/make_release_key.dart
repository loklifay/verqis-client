// Creates the release keystore, once per project.
//
//   dart run tool/make_release_key.dart [--store <path>] [--alias <name>]

import 'dart:convert';
import 'dart:io';

import 'secrets.dart';
import 'script_support.dart';

/// Gradle resolves a relative `storeFile` against `android/`, this script
/// against the root.
const String defaultStore = '../verqis-release.p12';
const String defaultAlias = 'verqis';
const String propertiesPath = 'android/key.properties';

const String storePasswordVariable = 'VERQIS_STORE_PASSWORD';

const List<String> _algorithm = <String>[
  '-storetype',
  'PKCS12',
  '-keyalg',
  'RSA',
  '-keysize',
  '4096',
  '-validity',
  '10000',
];

Future<void> main(List<String> arguments) async {
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }

  final store = File(_option(arguments, '--store') ?? defaultStore);
  final alias = _option(arguments, '--alias') ?? defaultAlias;

  if (store.existsSync()) {
    fail(
      '${store.path} is already there. A release signed with a second key '
      'cannot update one signed with the first, so this is never overwritten: '
      'move it aside by hand if it is truly not the release key.',
    );
  }

  final password = _password(store.path);

  store.parent.createSync(recursive: true);
  final made = await _keytool(
    <String>[
      '-genkeypair',
      ..._algorithm,
      '-keystore',
      store.path,
      '-alias',
      alias,
      '-dname',
      'CN=Verqis, O=Verqis',
    ],
    password: password,
    prompts: 2,
  );
  if (made.exitCode != 0) {
    stderr
      ..writeln(made.stdout)
      ..writeln(made.stderr);
    fail('keytool failed; nothing was written.');
  }

  final written = store.absolute.path.replaceAll(r'\', '/');
  File(propertiesPath).writeAsStringSync(_properties(written, alias));
  stdout
    ..writeln('$propertiesPath — $written, alias $alias')
    ..writeln('');
  await _printFingerprint(store.path, alias, password);
  stdout
    ..writeln('')
    ..writeln('Keep the keystore and its password somewhere this machine is')
    ..writeln('not: losing either ends updates for everyone who has the')
    ..writeln('application. Set the password before a release build:')
    ..writeln('')
    ..writeln(r'  $env:VERQIS_STORE_PASSWORD = "…"     # PowerShell')
    ..writeln(r'  export VERQIS_STORE_PASSWORD=…       # bash');
}

String _properties(String store, String alias) =>
    '''
# Written by tool/make_release_key.dart. Neither this file nor the keystore it
# names belongs in the repository: both are in .gitignore.
#
# The passwords are not here. Gradle reads VERQIS_STORE_PASSWORD from the
# environment or from the .env file beside the repositories, and
# VERQIS_KEY_PASSWORD when the key has one of its own.
#
# The path is absolute on purpose: a relative one is resolved against android/
# by Gradle and against the project root by the script that wrote this.
storeFile=$store
keyAlias=$alias
''';

Future<void> _printFingerprint(
  String store,
  String alias,
  String password,
) async {
  final listed = await _keytool(
    <String>['-list', '-v', '-keystore', store, '-alias', alias],
    password: password,
    prompts: 1,
  );
  if (listed.exitCode != 0) return;
  for (final line in listed.stdout.toString().split('\n')) {
    if (line.contains('SHA256:') || line.contains('SHA1:')) {
      stdout.writeln('  ${line.trim()}');
    }
  }
}

/// The password goes on stdin, since a command line is readable by every process.
Future<ProcessResult> _keytool(
  List<String> arguments, {
  required String password,
  required int prompts,
}) async {
  final keytool = await Process.start('keytool', arguments);
  keytool.stdin.write(List<String>.filled(prompts, '$password\n').join());
  await keytool.stdin.flush();
  await keytool.stdin.close();
  final out = await keytool.stdout.transform(utf8.decoder).join();
  final failure = await keytool.stderr.transform(utf8.decoder).join();
  return ProcessResult(keytool.pid, await keytool.exitCode, out, failure);
}

/// The environment first, since a session without a console cannot be asked.
String _password(String store) {
  final set = secret(storePasswordVariable);
  if (set != null) {
    stdout.writeln('Password taken from $storePasswordVariable.');
    return set;
  }
  final typed = _ask('Password for $store: ');
  if (typed.length < 6) {
    fail('keytool refuses a password shorter than six characters.');
  }
  if (_ask('Again: ') != typed) fail('The two do not match.');
  return typed;
}

String _ask(String prompt) {
  stdout.write(prompt);
  final hidden = _echo(on: false);
  if (!hidden) stdout.write('(this terminal shows it) ');
  final typed = _line();
  if (hidden) _echo(on: true);
  stdout.writeln('');
  if (typed == null) {
    fail(
      'There is no terminal here to type a password into. Either run this '
      'from a terminal of your own, or set $storePasswordVariable to the '
      'password the keystore is to have and run it again.',
    );
  }
  return typed;
}

/// `hasTerminal` answers true under an agent's shell, and `readLineSync` then
/// throws.
String? _line() {
  try {
    return stdin.readLineSync();
  } on StdinException {
    return null;
  }
}

/// False without a terminal, where reading the mode throws.
bool _echo({required bool on}) {
  try {
    stdin.echoMode = on;
    return true;
  } on StdinException {
    return false;
  }
}

String? _option(List<String> arguments, String name) {
  final flag = arguments.indexOf(name);
  if (flag < 0 || flag + 1 >= arguments.length) return null;
  return arguments[flag + 1];
}
