/// The engine module the client pins, which the server builds too, and the
/// tools tag `amneziavpn/amneziawg-go:latest` checked out on 2026-10-22.
const String awgGoTag = 'v3.1.20261221';
const String awgToolsTag = 'v3.1.20260812';

/// Bump with the patch's output. `tool/awg_engine_patch.dart` marks its copy
/// with it, and an image built at a lower one is offered a rebuild.
const int awgEnginePatchRevision = 10;

const String awgBuildGo = '1.27.5';
const String _alpine = '3.24';

/// The patched files of the module, written by
/// `dart run tool/awg_engine_patch.dart --server`.
const String awgEngineServerRoot = 'server/awg_engine';
const List<String> awgEngineServerSources = <String>[
  'LICENSE',
  'conn/bind_std.go',
  'conn/bind_windows.go',
  'device/noise-protocol.go',
  'device/obf.go',
  'device/peer.go',
  'device/receive.go',
  'device/uapi.go',
  'go.mod',
  'go.sum',
  'tun/offload_linux.go',
];

/// What the screen of the machine reads off an image. The original's carries
/// none of them.
abstract final class AwgImageLabels {
  static const String engine = 'org.verqis.awg-engine';
  static const String patch = 'org.verqis.awg-patch';
  static const String go = 'org.verqis.go';
}

const String _awgModule = 'github.com/amnezia-vpn/amneziawg-go/v3';

const String _pulledBase = 'FROM docker.io/amneziavpn/amneziawg-go:latest';

/// The image's own Dockerfile, stage for stage, with the engine taken from
/// the module proxy, which checks it against the checksum database, rather
/// than from a tag that can move.
const String _compiledBase =
    '''
FROM docker.io/library/golang:$awgBuildGo-alpine$_alpine AS awg
COPY src/ /patch/
RUN go mod download $_awgModule@$awgGoTag && \\
  cp -R "\$(go env GOMODCACHE)/$_awgModule@$awgGoTag" /awg && \\
  chmod -R u+w /awg && cp -R /patch/. /awg/ && \\
  cd /awg && CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /usr/bin/amneziawg-go .

FROM docker.io/library/alpine:$_alpine AS tools
RUN apk add --no-cache git build-base linux-headers && \\
  git clone --depth 1 --branch $awgToolsTag https://github.com/amnezia-vpn/amneziawg-tools.git /amneziawg-tools && \\
  make -C /amneziawg-tools/src

FROM docker.io/library/alpine:$_alpine
LABEL ${AwgImageLabels.engine}="$awgGoTag" ${AwgImageLabels.patch}="$awgEnginePatchRevision" ${AwgImageLabels.go}="$awgBuildGo"
RUN apk --no-cache add iproute2 iptables bash
COPY --from=tools /amneziawg-tools/src/wg /usr/bin/awg
COPY --from=tools /amneziawg-tools/src/wg-quick/linux.bash /usr/bin/awg-quick
RUN chmod +x /usr/bin/awg /usr/bin/awg-quick && \\
  ln -s /usr/bin/awg /usr/bin/wg && \\
  ln -s /usr/bin/awg-quick /usr/bin/wg-quick
COPY --from=awg /usr/bin/amneziawg-go /usr/bin/amneziawg-go''';

/// Derived rather than copied, as the second entrance is: everything after the
/// base image is the original's and follows it on sync.
String compiledAwgDockerfile(String pulled) {
  if (!pulled.contains(_pulledBase)) {
    throw StateError(
      'The AmneziaWG Dockerfile no longer starts from $_pulledBase',
    );
  }
  return pulled.replaceFirst(_pulledBase, _compiledBase);
}
