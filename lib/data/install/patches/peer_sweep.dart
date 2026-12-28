import '../../ssh/container_runtime.dart';
import '../container_paths.dart';

/// The awk twin of `commentPeerSection`. The key is matched with `index`, since
/// `+` and `/` in it would act as a regular expression.
const String _commentPeerProgram = r'''
function flush(  i) {
  if (n == 0) return
  for (i = 1; i <= n; i++) {
    if (peer && found && !commented && lines[i] !~ /^[ \t]*$/)
      print "#" lines[i]
    else
      print lines[i]
  }
  n = 0; peer = 0; found = 0; commented = 0
}
/^[ \t]*#*[ \t]*\[/ {
  flush()
  peer = ($0 ~ /^[ \t]*#*[ \t]*\[Peer\]/)
  commented = ($0 ~ /^[ \t]*#/)
}
{
  if (index($0, key) > 0) found = 1
  lines[++n] = $0
}
END { flush() }
''';

/// The lines of every `[Peer]` section left in: a key among them is exactly a
/// peer [_commentPeerProgram] would still comment out.
const String _livePeerLinesProgram = r'''
/^[ \t]*#*[ \t]*\[/ { peer = ($0 ~ /^[ \t]*\[Peer\]/) }
peer && $0 !~ /^[ \t]*$/ { print }
''';

/// Shell functions over `$config`, scratch under `$dir`: `live_peers` reads the
/// file once, `is_live KEY` asks that reading, `shut_out KEY` comments the peer
/// out and reads the file again, `sync_peers` hands the file to the interface.
String peerSweepFunctions(ContainerPaths paths) =>
    '''
comment_program=\$(cat <<'AWK'
$_commentPeerProgram
AWK
)
live_program=\$(cat <<'AWK'
$_livePeerLinesProgram
AWK
)

live_peers() {
  awk "\$live_program" "\$config" > "\$dir/live" 2>/dev/null || : > "\$dir/live"
}

is_live() {
  grep -qF -e "\$1" "\$dir/live"
}

shut_out() {
  ${underConfigLock(r'"$config"', r'comment_out "$1"')} && live_peers
}

comment_out() {
  if awk -v key="\$1" "\$comment_program" "\$config" > "\$config.sweeping"; then
    mv "\$config.sweeping" "\$config"
  else
    rm -f "\$config.sweeping"
    return 1
  fi
}

sync_peers() {
  ${underConfigLock(r'"$config"', 'strip_and_sync')}
}

strip_and_sync() {
  ${paths.binary}-quick strip "\$config" > "\$dir/stripped" \\
    && ${paths.binary} syncconf "\$interface" "\$dir/stripped"
  rm -f "\$dir/stripped"
}
''';
