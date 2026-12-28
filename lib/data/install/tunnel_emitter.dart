import '../../domain/protocol/vpn_protocol.dart';
import '../config/awg_conf.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';
import 'freebsd_host.dart';

/// In the directory name so it reaches the emitter's command line, which is
/// what `pkill -f` sweeps by.
const String tunnelEmitterMark = 'verqis-awg-probe';

/// What clients before the rename started it under. One left running would
/// still hold [tunnelEmitterPort].
const String _formerMark = 'amnezia-awg-probe';

const String _probeDirectory = '/tmp/$tunnelEmitterMark';
const String _probeFile = 'payload.bin';
const String _probeEmitter = '$_probeDirectory/emit';

const String _pingPath = '/ping';
const String _sinkPath = '/sink';

/// Run by `nc -lk -e`. The request is drained first, or the body often arrives
/// as a reset and reads as a dead candidate. The sink answers with the count it
/// read, so bytes still in the sender's buffer do not pass for arrived ones.
const String _emitterScript =
    '''
#!/bin/sh
cr=\$(printf '\\r')
IFS= read -r request
length=0
while IFS= read -r line; do
  line=\${line%\$cr}
  [ -z "\$line" ] && break
  case "\$line" in
    [Cc][Oo][Nn][Tt][Ee][Nn][Tt]-[Ll][Ee][Nn][Gg][Tt][Hh]:*)
      length=\${line#*:}
      length=\${length# }
      ;;
  esac
done
case "\$length" in
  ''|*[!0-9]*) length=0 ;;
esac
case "\$request" in
  'POST $_sinkPath '*)
    received=\$(head -c "\$length" | wc -c)
    printf 'HTTP/1.0 200 OK\\r\\n'
    printf 'Content-Type: text/plain\\r\\n'
    printf 'Content-Length: %s\\r\\n' "\${#received}"
    printf 'Connection: close\\r\\n'
    printf '\\r\\n'
    printf '%s' "\$received"
    exit 0
    ;;
esac
body=$_probeDirectory/$_probeFile
case "\$request" in
  'GET $_pingPath '*) body=/dev/null ;;
esac
size=\$(wc -c < "\$body")
printf 'HTTP/1.0 200 OK\\r\\n'
printf 'Content-Type: application/octet-stream\\r\\n'
printf 'Content-Length: %s\\r\\n' "\$size"
printf 'Connection: close\\r\\n'
printf '\\r\\n'
exec cat "\$body"
''';

/// An empty answer from the emitter behind [payload]: a round trip through the
/// tunnel that costs no bandwidth.
Uri tunnelEmitterPing(Uri payload) => payload.replace(path: _pingPath);

/// Where the emitter behind [payload] reads a posted body and answers with how
/// many bytes it read.
Uri tunnelEmitterSink(Uri payload) => payload.replace(path: _sinkPath);

/// Bracketed, otherwise `pkill -f` would match and kill its own shell.
String _patternOf(String mark) => '"[${mark[0]}]${mark.substring(1)}"';

final String _probePattern = _patternOf(tunnelEmitterMark);

/// Not published, so it is reachable only through the tunnel being measured.
const int tunnelEmitterPort = 8452;

/// About six seconds at a hundred megabits.
const int tunnelEmitterMegabytes = 64;

/// Read off the config: the address is whatever `AWG_SUBNET_IP` was.
Future<String?> readTunnelAddress({
  required SshSession session,
  required DockerContainer container,
}) async {
  final conf = await session.readTextFromContainer(
    container.wireName,
    containerPathsOf(container).config,
  );
  final address = readAwgField(conf, 'Address');
  if (address == null) return null;

  final bare = address.split(',').first.trim().split('/').first.trim();
  return bare.isEmpty ? null : bare;
}

/// Starts the emitter once per run, as it survives the interface restarting,
/// and returns where to pull from, or null when it could not start.
Future<Uri?> raiseTunnelEmitter({
  required SshSession session,
  required DockerContainer container,
}) async {
  // FreeBSD's `nc` has no `-e`, and on a host the port would face the world.
  await requireDocker(session);
  await dropTunnelEmitter(session: session, container: container);

  final address = await readTunnelAddress(
    session: session,
    container: container,
  );
  if (address == null) return null;

  await session.run(
    'sudo docker exec -i ${container.wireName} sh -c '
    "'mkdir -p $_probeDirectory && "
    'dd if=/dev/urandom of=$_probeDirectory/$_probeFile '
    "bs=1M count=$tunnelEmitterMegabytes 2>/dev/null'",
  );
  await session.uploadTextToContainer(
    container.wireName,
    _emitterScript,
    _probeEmitter,
  );
  await session.run(
    'sudo docker exec -i ${container.wireName} chmod 700 $_probeEmitter',
  );
  await session.run(
    'sudo docker exec -d ${container.wireName} '
    'nc -lk -p $tunnelEmitterPort -e $_probeEmitter',
  );

  // `docker exec -d` reports only that the exec started.
  final running = await session.run(
    'sudo docker exec -i ${container.wireName} pgrep -f $_probePattern',
  );
  if (running.exitCode != 0) {
    await dropTunnelEmitter(session: session, container: container);
    return null;
  }

  return Uri.parse('http://$address:$tunnelEmitterPort/$_probeFile');
}

/// Two commands, otherwise the sweep would match the removal's command line.
/// Safe with nothing there, so it also runs before each run.
Future<void> dropTunnelEmitter({
  required SshSession session,
  required DockerContainer container,
}) async {
  for (final mark in const [tunnelEmitterMark, _formerMark]) {
    await session.run(
      'sudo docker exec -i ${container.wireName} pkill -f ${_patternOf(mark)} '
      '|| true',
    );
    await session.run(
      'sudo docker exec -i ${container.wireName} rm -rf /tmp/$mark',
    );
  }
}
