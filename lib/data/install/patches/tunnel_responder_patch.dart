import 'dart:convert';

import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/obfuscation_handover.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/json_read.dart';
import '../../config/managed_rules_codec.dart';
import '../../config/obfuscation_handover_codec.dart';
import '../legacy_names.dart';
import '../server_patch.dart';
import '../tunnel_emitter.dart';

/// A container's listener for its devices inside the tunnel, on an unpublished
/// port. It serves the files beside it, the next switch's obfuscation set too,
/// so a recreated container answers that set again.
final class TunnelResponderPatch implements ServerPatch {
  const TunnelResponderPatch();

  static const int port = managedRulesPort;

  static const String directory = '$verqisDirectory/responder';
  static const String rulesDocument = '$directory/rules.json';
  static const String _responder = '$directory/serve';

  /// In the settings: the prepared set's document, absent when none is.
  static const String preparedKey = 'prepared';

  /// Bracketed, otherwise `pkill -f` would match its own shell.
  static const String _pattern = "'[v]erqis/responder/serve'";

  /// What an older client's rule patch ran on the same port.
  static const String _legacyPattern = "'[m]anaged-rules/serve'";

  static String preparedPath(String containerName) =>
      '$directory/obfuscation/$containerName';

  /// The tunnel addresses that fetched the prepared set, one per line, in the
  /// kernel's hex.
  static String takenPath(String containerName) =>
      '${preparedPath(containerName)}.taken';

  /// What [apply] takes to answer [prepared], or nothing when null.
  static Map<String, Object?> request({String? prepared}) => {
    preparedKey: ?prepared,
  };

  static ObfuscationSource? sourceOf(Map<String, Object?> settings) =>
      decodeObfuscationSource(settings);

  static String? preparedOf(Map<String, Object?> settings) =>
      readString(settings, preparedKey);

  @override
  ServerPatchId get id => ServerPatchId.tunnelResponder;

  @override
  PatchControl get control => PatchControl.withContainer;

  @override
  Set<DockerContainer> get containers => DockerContainer.wireGuardFamily;

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async =>
      const PatchPrecheck.ready();

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final address = await readTunnelAddress(
      session: context.session,
      container: context.docker,
    );
    if (address == null) {
      throw const PatchFailure(PatchFailureReason.containerUnreachable);
    }
    final source = ObfuscationSource(address: address, port: port);
    final prepared = preparedOf(context.settings);
    return PatchApplication(
      settings: {
        ...encodeObfuscationSource(source),
        ...request(prepared: prepared),
      },
      containerHook: _containerHook(
        source,
        containerName: context.containerName,
        prepared: prepared,
      ),
    );
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.runScriptInContainer(
      context.containerName,
      '#!/bin/sh\npkill -f $_pattern\nrm -rf $directory\nexit 0\n',
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '"pgrep -f $_pattern >/dev/null && echo answering || echo silent"',
    );
    if (answer.stdout.contains('answering')) return ServerPatchState.applied;
    return answer.stdout.contains('silent')
        ? ServerPatchState.absent
        : ServerPatchState.unknown;
  }

  /// A prepared set that differs from the one on disk starts a fresh list of
  /// who fetched it. The same set laid again at a start keeps the list.
  static String _containerHook(
    ObfuscationSource source, {
    required String containerName,
    required String? prepared,
  }) {
    final responder = base64.encode(
      utf8.encode(tunnelResponderScript(directory)),
    );
    final file = preparedPath(containerName);
    final taken = takenPath(containerName);
    final lay = switch (prepared) {
      final String document =>
        '''
echo '${base64.encode(utf8.encode(document))}' | base64 -d > $file.next
cmp -s $file.next $file || { mv $file.next $file; rm -f $taken; }
rm -f $file.next''',
      null => 'rm -f $file $taken',
    };
    return '''
#!/bin/sh
# Written by the Verqis client: answers devices inside the tunnel only.
mkdir -p $directory/obfuscation
echo '$responder' | base64 -d > $_responder
chmod 755 $_responder
$lay
pkill -f $_legacyPattern
pkill -f $_pattern
nohup nc -lk -s ${source.address} -p ${source.port} -e $_responder >/dev/null 2>&1 &
''';
  }
}

/// No more lines than a subnet holds addresses.
const int _takenLimit = 1024;

/// Run by `nc -lk -e` per request, serving [directory] and 404 otherwise. The
/// request is drained first, or the answer arrives as a reset. The fetcher is
/// the peer address in `/proc/net`, which the tunnel does not let anyone forge.
String tunnelResponderScript(String directory) =>
    '#!/bin/sh\ndir=$directory\nlimit=$_takenLimit\n'
    r'''
cr=$(printf '\r')
IFS= read -r request
while IFS= read -r line; do
  line=${line%$cr}
  [ -z "$line" ] && break
done
body=/dev/null
taken=
case "$request" in
  'GET /rules '*) [ -f "$dir/rules.json" ] && body=$dir/rules.json ;;
  'GET /obfuscation/'*)
    name=${request#GET /obfuscation/}
    name=${name%% *}
    case "$name" in
      ''|*[!a-z0-9-]*) ;;
      *)
        if [ -f "$dir/obfuscation/$name" ]; then
          body=$dir/obfuscation/$name
          taken=$dir/obfuscation/$name.taken
        fi ;;
    esac ;;
esac
if [ "$body" = /dev/null ]; then status='404 Not Found'; else status='200 OK'; fi
if [ -n "$taken" ]; then
  inode=$(readlink /proc/self/fd/0)
  inode=${inode#socket:[}
  inode=${inode%]}
  peer=$(awk -v inode="$inode" '$10 == inode { print $3; exit }' /proc/net/tcp /proc/net/tcp6 2>/dev/null)
  peer=${peer%:*}
  if [ -n "$peer" ] && ! grep -qxF "$peer" "$taken" 2>/dev/null &&
    [ "$(cat "$taken" 2>/dev/null | wc -l)" -lt "$limit" ]; then
    echo "$peer" >> "$taken"
  fi
fi
size=$(wc -c < "$body")
printf 'HTTP/1.0 %s\r\n' "$status"
printf 'Content-Type: application/json\r\n'
printf 'Content-Length: %s\r\n' "$size"
printf 'Connection: close\r\n'
printf '\r\n'
exec cat "$body"
''';
