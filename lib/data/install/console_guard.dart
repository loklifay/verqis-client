/// What a console line may cost that cannot be taken back from here.
enum ConsoleDanger { erasesData, cutsAccess, stopsMachine }

/// A guess from the words, not a parse of the shell: it catches the commands
/// typed by hand, and a determined line passes it.
ConsoleDanger? consoleDangerOf(String command) {
  if (command.replaceAll(' ', '').contains(':(){')) {
    return ConsoleDanger.stopsMachine;
  }
  for (final segment in command.split(_separators)) {
    final danger = _segmentDanger(segment);
    if (danger != null) return danger;
  }
  return null;
}

final RegExp _separators = RegExp(r'&&|\|\||[;|&\n]');
final RegExp _diskWrite = RegExp(r'>\s*/dev/(sd|hd|vd|xvd|nvme|mmcblk)');
final RegExp _keysOverwrite = RegExp(r'(^|[^>])>\s*\S*authorized_keys');

const Set<String> _prefixes = {
  'sudo',
  'doas',
  'nohup',
  'time',
  'command',
  'exec',
  'env',
};

const Set<String> _sshUnits = {
  'ssh',
  'sshd',
  'ssh.service',
  'sshd.service',
  'ssh.socket',
  'networking',
  'networking.service',
  'NetworkManager',
  'systemd-networkd',
};

ConsoleDanger? _segmentDanger(String segment) {
  if (_diskWrite.hasMatch(segment)) return ConsoleDanger.erasesData;
  if (_keysOverwrite.hasMatch(segment)) return ConsoleDanger.cutsAccess;

  final words = _wordsOf(segment);
  if (words.isEmpty) return null;
  final program = words.first.split('/').last;
  final arguments = words.sublist(1);
  final flags = arguments.where((word) => word.startsWith('-')).toList();
  final targets = arguments.where((word) => !word.startsWith('-')).toList();

  switch (program) {
    case 'reboot' || 'shutdown' || 'poweroff' || 'halt':
      return ConsoleDanger.stopsMachine;
    case 'init' || 'telinit'
        when targets.any((word) => word == '0' || word == '6'):
      return ConsoleDanger.stopsMachine;
    case 'systemctl':
      final verb = targets.firstOrNull;
      if (const {
        'reboot',
        'poweroff',
        'halt',
        'kexec',
        'rescue',
        'emergency',
      }.contains(verb)) {
        return ConsoleDanger.stopsMachine;
      }
      if (const {'stop', 'disable', 'mask', 'kill'}.contains(verb) &&
          targets.skip(1).any(_sshUnits.contains)) {
        return ConsoleDanger.cutsAccess;
      }
    case 'service'
        when targets.length >= 2 &&
            _sshUnits.contains(targets[0]) &&
            targets[1] == 'stop':
      return ConsoleDanger.cutsAccess;
    case 'pkill' || 'killall' when targets.contains('sshd'):
      return ConsoleDanger.cutsAccess;
    case 'iptables' || 'ip6tables':
      final policy = arguments.indexOf('-P');
      if (flags.contains('-F') ||
          flags.contains('--flush') ||
          (policy >= 0 && arguments.skip(policy).any(_refuses))) {
        return ConsoleDanger.cutsAccess;
      }
    case 'nft' when targets.contains('flush') && targets.contains('ruleset'):
      return ConsoleDanger.cutsAccess;
    case 'ufw'
        when const {'enable', 'reset'}.contains(targets.firstOrNull) ||
            (targets.firstOrNull == 'default' && targets.any(_refuses)):
      return ConsoleDanger.cutsAccess;
    case 'ip' when targets.contains('link') && targets.contains('down'):
      return ConsoleDanger.cutsAccess;
    case 'passwd' || 'userdel' || 'deluser':
      return ConsoleDanger.cutsAccess;
    case 'rm' when targets.any((word) => word.endsWith('authorized_keys')):
      return ConsoleDanger.cutsAccess;
    case 'rm' || 'chmod' || 'chown'
        when flags.any(_recursive) && targets.any(_wholeTree):
      return ConsoleDanger.erasesData;
    case 'find' when flags.contains('-delete') && targets.any(_wholeTree):
      return ConsoleDanger.erasesData;
    case 'wipefs':
      return ConsoleDanger.erasesData;
    case 'dd' when targets.any((word) => word.startsWith('of=/dev/')):
      return ConsoleDanger.erasesData;
    case 'shred' when targets.any((word) => word.startsWith('/dev/')):
      return ConsoleDanger.erasesData;
    case 'docker' || 'podman' when _dockerErases(targets):
      return ConsoleDanger.erasesData;
  }
  if (program.startsWith('mkfs')) return ConsoleDanger.erasesData;
  return null;
}

List<String> _wordsOf(String segment) {
  final words = [
    for (final word in segment.trim().split(RegExp(r'\s+')))
      if (word.isNotEmpty) word.replaceAll(RegExp('["\']'), ''),
  ];
  var start = 0;
  while (start < words.length) {
    final word = words[start];
    if (_prefixes.contains(word) || RegExp(r'^\w+=').hasMatch(word)) {
      start++;
    } else if (start > 0 && word.startsWith('-')) {
      start += word == '-u' || word == '-g' ? 2 : 1;
    } else {
      break;
    }
  }
  return start >= words.length ? const [] : words.sublist(start);
}

bool _refuses(String word) =>
    word == 'DROP' || word == 'REJECT' || word == 'deny' || word == 'reject';

bool _recursive(String flag) =>
    flag == '--recursive' ||
    (!flag.startsWith('--') && flag.contains(RegExp('[rR]')));

/// The root, a home, everything here, or a directory right under the root.
bool _wholeTree(String path) =>
    const {
      '/',
      '/*',
      '~',
      '~/',
      '~/*',
      '*',
      '.',
      '..',
      './*',
      r'$HOME',
    }.contains(path) ||
    RegExp(r'^/[^/*]+/?\*?$').hasMatch(path) ||
    path.startsWith('/opt/amnezia') ||
    path.startsWith('/opt/verqis') ||
    path.startsWith('/var/lib/docker');

/// Containers and volumes carry the keys and the accesses of the tunnels.
bool _dockerErases(List<String> words) {
  final command = words.take(2).toList();
  return switch (command) {
    ['rm', ...] => true,
    ['container' || 'volume', 'rm' || 'prune'] => true,
    ['system', 'prune'] => true,
    _ => false,
  };
}
