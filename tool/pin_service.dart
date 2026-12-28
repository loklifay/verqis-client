import 'dart:io';

const String pinFile = 'service.ref';
const String _serviceDirectory = '../verqis-service';

Future<void> main(List<String> arguments) async {
  final head = await serviceHead();
  if (head == null) {
    stderr.writeln('No git repository at $_serviceDirectory.');
    exit(1);
  }
  final pinned = pinnedService();
  if (arguments.contains('--check')) {
    if (pinned == head) {
      stdout.writeln('$pinFile names HEAD of the service — $head');
      return;
    }
    stderr.writeln(
      '$pinFile names ${pinned ?? 'nothing'}, the service is at $head. '
      'Run: dart run tool/pin_service.dart',
    );
    exit(1);
  }

  final dirty = await Process.run('git', <String>[
    '-C',
    _serviceDirectory,
    'status',
    '--porcelain',
  ]);
  if ('${dirty.stdout}'.trim().isNotEmpty) {
    stderr.writeln(
      '! $_serviceDirectory has uncommitted changes; the pin names its last '
      'commit, which does not carry them.',
    );
  }
  File(pinFile).writeAsStringSync('$head\n');
  stdout.writeln('$pinFile — $head');
}

Future<String?> serviceHead() async {
  final result = await Process.run('git', <String>[
    '-C',
    _serviceDirectory,
    'rev-parse',
    'HEAD',
  ]);
  return result.exitCode == 0 ? '${result.stdout}'.trim() : null;
}

String? pinnedService() {
  final file = File(pinFile);
  return file.existsSync() ? file.readAsStringSync().trim() : null;
}
