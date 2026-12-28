import 'dart:convert';

import 'ssh_session.dart';

/// What `uname -s` names. Anything but Linux and FreeBSD is refused before a
/// single script runs.
enum HostSystem {
  linux,
  freeBsd,
  unsupported;

  ContainerRuntime get runtime => switch (this) {
    HostSystem.freeBsd => const FreeBsdHostRuntime(),
    HostSystem.linux || HostSystem.unsupported => const DockerRuntime(),
  };
}

const String hostSystemCommand = 'uname -s';

HostSystem hostSystemOf(String stdout) {
  final named = stdout
      .split('\n')
      .map((line) => line.trim())
      .firstWhere((line) => line.isNotEmpty, orElse: () => '');
  return switch (named) {
    'Linux' => HostSystem.linux,
    'FreeBSD' => HostSystem.freeBsd,
    _ => HostSystem.unsupported,
  };
}

/// Where a protocol's files and processes live. A FreeBSD host has no
/// container: the container's paths are the host's own, so callers keep one
/// set of paths and only the command that reaches them changes.
sealed class ContainerRuntime {
  const ContainerRuntime();

  /// Runs the rest of the command inside [container] with stdin attached.
  String exec(String container);

  /// Leaves the rest of the command running after the channel closes.
  String execDetached(String container);

  /// One line: the command travels on the shell's stdin, where a second line
  /// would be swallowed by the first `docker exec -i`.
  String uploadCommand({
    required String container,
    required String stagedPath,
    required String remotePath,
    required bool append,
  });

  /// Exits zero once [interface] exists.
  String interfaceShown(String interface);

  String ipv6Shown(String interface);

  /// Creates an AmneziaWG interface by hand, or exits nonzero.
  String interfaceAdded(String interface);

  String interfaceRemoved(String interface);

  /// The first global address with its prefix, as `fd00::1/64`.
  String? globalIpv6Of(String output);

  /// Removes the script even when it fails, and keeps its exit code.
  String scriptCommand({
    required String container,
    required String remotePath,
    String shell = 'bash',
  }) =>
      '${exec(container)} sh -c '
      '${quoteForShell('$shell $remotePath; status=\$?; '
      'rm -f $remotePath; exit \$status')}';

  String readCommand(String container, String remotePath) =>
      '${exec(container)} sh -c "${_hexOf(remotePath)}"';

  /// Each file's hex after a line of its own, which hex never holds.
  String readAllCommand(String container, List<String> remotePaths) =>
      '${exec(container)} sh -c "'
      '${[for (final path in remotePaths) 'echo $_fileMarker; ${_hexOf(path)}'].join('; ')}"';

  static String _hexOf(String path) =>
      "xxd -p '$path' 2>/dev/null || od -An -v -tx1 '$path'";

  /// What this host's engine takes as a server `awg0.conf`.
  String awgServerConf(String conf) => conf;

  /// `syncconf` takes the peers without dropping the live sessions. Under the
  /// lock, as a reading taken before a revoke would let the peer back in.
  String syncPeersCommand({
    required String container,
    required String binary,
    required String interface,
    required String config,
  }) =>
      '${exec(container)} bash -c '
      '${quoteForShell(underConfigLock(config, '$binary syncconf $interface <($binary-quick strip $config)'))}';
}

final class DockerRuntime extends ContainerRuntime {
  const DockerRuntime();

  @override
  String exec(String container) => 'sudo docker exec -i $container';

  @override
  String execDetached(String container) => 'sudo docker exec -d $container';

  @override
  String uploadCommand({
    required String container,
    required String stagedPath,
    required String remotePath,
    required bool append,
  }) => <String>[
    '${exec(container)} mkdir -p "\$(dirname $remotePath)"',
    if (append) ...[
      'sudo docker cp $stagedPath $container:$stagedPath',
      '${exec(container)} sh -c "cat $stagedPath >> $remotePath"',
      '${exec(container)} rm $stagedPath',
    ] else
      'sudo docker cp $stagedPath $container:$remotePath',
    // Always, never after `&&`: the staged copy carries the same secret.
    'sudo shred -u $stagedPath',
  ].join('; ');

  @override
  String interfaceShown(String interface) => 'ip link show $interface';

  @override
  String ipv6Shown(String interface) => 'ip -6 addr show dev $interface';

  @override
  String interfaceAdded(String interface) =>
      'ip link add $interface type amneziawg 2>/dev/null '
      '|| amneziawg-go $interface >/dev/null 2>&1';

  @override
  String interfaceRemoved(String interface) => 'ip link del $interface';

  @override
  String? globalIpv6Of(String output) =>
      _linuxGlobalIpv6.firstMatch(output)?.group(1);
}

/// [script] alone with the server config at [config], among the clients and the
/// sweeps of the server. Without `flock`, as on FreeBSD, it runs unlocked.
/// Nothing that stays running may start in it: it would keep the lock.
String underConfigLock(String config, String script) =>
    '( command -v flock > /dev/null 2>&1 && flock 9; $script ) 9> $config.lock';

const String _fileMarker = '@@verqis-file';

/// What [ContainerRuntime.readAllCommand] printed, [count] texts long whatever
/// the output: a file nobody answered for reads as empty.
List<String> textsOfReadAll(String stdout, int count) {
  final sections = stdout.split(_fileMarker).skip(1).map(textOfHex).toList();
  return [
    for (var index = 0; index < count; index++)
      index < sections.length ? sections[index] : '',
  ];
}

/// Odd or empty hex is a read that did not finish, not a file.
String textOfHex(String output) {
  final hex = output.replaceAll(RegExp(r'\s'), '');
  if (hex.isEmpty || hex.length.isOdd) return '';
  return utf8.decode(<int>[
    for (var index = 0; index < hex.length; index += 2)
      int.parse(hex.substring(index, index + 2), radix: 16),
  ], allowMalformed: true);
}

final RegExp _linuxGlobalIpv6 = RegExp(
  r'inet6\s+([0-9a-fA-F:]+/\d+)\s+scope\s+global',
);

/// The files hold the server's keys with no container around them, hence
/// mode 600 and a directory only root enters.
final class FreeBsdHostRuntime extends ContainerRuntime {
  const FreeBsdHostRuntime();

  @override
  String exec(String container) => 'sudo';

  @override
  String execDetached(String container) => 'sudo daemon -f';

  /// `rm -P` overwrites nothing since FreeBSD 13, and on ZFS no overwrite
  /// would reach the old blocks. The staged copy is only removed.
  @override
  String uploadCommand({
    required String container,
    required String stagedPath,
    required String remotePath,
    required bool append,
  }) => <String>[
    'sudo install -d -m 700 "\$(dirname $remotePath)"',
    if (append)
      'sudo sh -c "umask 077; cat $stagedPath >> $remotePath"'
    else
      'sudo install -m 600 $stagedPath $remotePath',
    'rm -f $stagedPath',
  ].join('; ');

  @override
  String interfaceShown(String interface) => 'ifconfig $interface';

  /// `if_amn` refuses an `H1`–`H4` equal to the plain WireGuard type it
  /// sends when the line is absent, so such a line stays a comment.
  @override
  String awgServerConf(String conf) =>
      conf.replaceAllMapped(_plainHeader, (match) => '# ${match[0]}');

  @override
  String ipv6Shown(String interface) => 'ifconfig $interface inet6';

  /// `amn` is the cloner `if_amn.ko` registers.
  @override
  String interfaceAdded(String interface) =>
      'ifconfig amn create name $interface >/dev/null';

  @override
  String interfaceRemoved(String interface) => 'ifconfig $interface destroy';

  @override
  String? globalIpv6Of(String output) {
    for (final match in _bsdIpv6.allMatches(output)) {
      final address = match.group(1)!;
      if (!address.toLowerCase().startsWith('fe80:')) {
        return '$address/${match.group(2)}';
      }
    }
    return null;
  }
}

final RegExp _plainHeader = RegExp(
  r'^H([1-4])[ \t]*=[ \t]*\1[ \t]*$',
  multiLine: true,
);

/// A link-local address carries `%awg0` and never matches.
final RegExp _bsdIpv6 = RegExp(r'inet6\s+([0-9a-fA-F:]+)\s+prefixlen\s+(\d+)');
