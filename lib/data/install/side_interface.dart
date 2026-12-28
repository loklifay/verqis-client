import 'package:meta/meta.dart';

/// A WireGuard interface a patch raises with `awg-quick` beside the tunnel of
/// an `amneziawg-go` container, reached through a routing table by mark. The
/// shell it writes reads `$dir/<name>.conf`, so the script declares `dir=` first.
@immutable
final class SideInterface {
  const SideInterface({
    required this.name,
    required this.table,
    required this.mark,
  });

  final String name;
  final int table;
  final String mark;

  /// An interface already up is changed with `syncconf`, otherwise what goes
  /// through it drops for a handshake.
  String get raise =>
      '''
if ip link show $name > /dev/null 2>&1; then
  awg-quick strip "\$dir/$name.conf" > "\$dir/.stripped"
  awg syncconf $name "\$dir/.stripped"
  rm -f "\$dir/.stripped"
else
  awg-quick up "\$dir/$name.conf"
fi
''';

  String lowerIn(String directory) =>
      '''
awg-quick down $directory/$name.conf > /dev/null 2>&1 \\
  || ip link del $name > /dev/null 2>&1 || true
''';

  /// Rules are deleted by mark until none match, which needs no exact text.
  String get dropRulesHelper =>
      '''
drop_rules() {
  for family in "-4" "-6"; do
    attempt=0
    while [ "\$attempt" -lt 32 ]; do
      ip \$family rule del fwmark $mark 2>/dev/null || break
      attempt=\$((attempt + 1))
    done
  done
}
''';

  /// Replies arriving on the interface can be dropped even under loose mode,
  /// as an address-less one always is. `all` must drop too, as the larger value
  /// wins. Its old value is kept and restored on removal.
  String rpFilterExemption(String directory) =>
      '''
kept=$directory/rp_filter.all
all_rpf=\$(sysctl -n net.ipv4.conf.all.rp_filter 2>/dev/null)
case "\$all_rpf" in '' | *[!0-9]*) all_rpf=0 ;; esac
if [ "\$all_rpf" != 0 ]; then
  [ -f "\$kept" ] || echo "\$all_rpf" > "\$kept"
  sysctl -w net.ipv4.conf.all.rp_filter=0 > /dev/null 2>&1
fi
sysctl -w net.ipv4.conf.$name.rp_filter=0 > /dev/null 2>&1
''';

  String rpFilterRestore(String directory) =>
      '''
if [ -f $directory/rp_filter.all ]; then
  sysctl -w \\
    net.ipv4.conf.all.rp_filter="\$(cat $directory/rp_filter.all)" \\
    > /dev/null 2>&1
fi
''';
}
