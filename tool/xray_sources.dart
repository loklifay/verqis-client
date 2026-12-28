// Prepares the sources libxray is bound from, for `tool/build_engines.dart`.
//
//   dart run tool/xray_sources.dart [tag]
//   dart run tool/xray_sources.dart --check

import 'dart:io';

import 'package:archive/archive.dart' show ArchiveFile, ZipDecoder;
import 'package:cryptography/cryptography.dart';

import 'build_lock.dart';
import 'go_toolchain.dart';
import 'xray_core_patch.dart';
import 'script_support.dart';

const String repository = 'amnezia-vpn/amnezia-libxray';

const String defaultTag = 'v1.0.3';

/// GitHub's archive endpoint answers 502 and 504 to CI runners.
const String _keptArchives = 'tool/libxray';

/// A mismatch means the tag moved or the archive was regenerated.
const Map<String, String> digests = <String, String>{
  'v1.0.3': '3b1194c2a76e73913fdae49983c40a219c45a164ebdae72ef1297469348de730',
};

/// The release the engines are built from, or the last one before their commit
/// on `main`.
const String xrayEngineRelease = 'v26.12.22';

/// A commit of `main`, as upstream's tags are not semver.
const String xrayCoreVersion = 'v1.260327.1-0.20261222153708-cb0b20ee851d';

/// The release the `amnezia-xray` container installs.
const String xrayServerRelease = 'v26.12.22';

const String xrayServerCoreVersion =
    'v1.260327.1-0.20261222153708-cb0b20ee851d';

/// The sync writes [xrayServerRelease] into it.
const String containerDockerfile = 'assets/server_scripts/xray/Dockerfile';

const String workRoot = 'build/libxray';

const String _dpiProbeModule = 'verqis.local/dpiprobe';
const String _dpiModule = 'verqis.local/dpi';
const String _netkitModule = 'verqis.local/netkit';

const String _xrayProbeModule = 'verqis.local/xrayprobe';

/// Removed after the run, so `go mod tidy` of the wrapper never walks them.
const Map<String, String> _coreTests = <String, String>{
  'tool/xray_core/verqis_udp_route_test.go':
      'proxy/tun/verqis_udp_route_test.go',
  'tool/xray_names/verqis_names_test.go':
      'proxy/vless/outbound/verqis_names_test.go',
  'tool/xray_dns/verqis_session_test.go': 'app/dns/verqis_session_test.go',
};

const Map<String, String> _wrapperTests = <String, String>{
  'tool/xray_wrapper/verqis_tun_test.go': 'xray/verqis_tun_test.go',
  'tool/xray_wrapper/verqis_memory_test.go': 'xray/verqis_memory_test.go',
  'tool/xray_wrapper/verqis_swap_test.go': 'xray/verqis_swap_test.go',
  'tool/xray_wrapper/verqis_validate_test.go': 'xray/verqis_validate_test.go',
  'tool/xray_wrapper/verqis_bypass_test.go': 'xray/verqis_bypass_test.go',
  'tool/xray_wrapper/verqis_process_test.go': 'xray/verqis_process_test.go',
  'tool/xray_wrapper/verqis_masque_test.go': 'xray/verqis_masque_test.go',
  'tool/xray_wrapper/verqis_names_test.go': 'xray/verqis_names_test.go',
  'tool/xray_wrapper/verqis_file_test.go': 'xray/verqis_file_test.go',
  'tool/xray_wrapper/verqis_boundary_test.go': 'verqis_boundary_test.go',
};

Future<void> main(List<String> arguments) async {
  if (arguments.length > 1) {
    fail('Usage: dart run tool/xray_sources.dart [tag | --check]');
  }
  await holdBuildLock();
  final String go = await findGo();
  if (arguments case ['--check']) {
    final Directory sources = await prepareXraySources(go: go);
    final int core = await _testIn(
      go,
      '$workRoot/xray-core-$xrayCoreVersion',
      _coreTests,
      <String>['./app/dns', './proxy/tun', './proxy/vless/outbound'],
    );
    exit(
      core != 0
          ? core
          : await _testIn(go, sources.path, _wrapperTests, <String>[
              '.',
              './xray',
            ]),
    );
  }
  final Directory sources = await prepareXraySources(
    go: go,
    tag: arguments.isEmpty ? defaultTag : arguments.single,
  );
  stdout.writeln('${sources.path} — ready to bind');
}

Future<Directory> prepareXraySources({
  required String go,
  String tag = defaultTag,
}) async {
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }

  final String? expected = digests[tag];
  if (expected == null) {
    fail(
      'No known digest for $repository $tag. Add it to tool/xray_sources.dart '
      'after checking the archive.',
    );
  }

  _checkContainerVersion();

  final Directory work = Directory(workRoot);
  final Directory sources = Directory(
    '$workRoot/amnezia-libxray-${tag.substring(1)}',
  );
  final File marker = File('${sources.path}/.unpacked-from');
  final String provenance = '$tag $expected';

  if (marker.existsSync() && marker.readAsStringSync() == provenance) {
    stdout.writeln('Reusing ${sources.path}');
  } else {
    if (sources.existsSync()) {
      sources.deleteSync(recursive: true);
    }
    await work.create(recursive: true);

    final File kept = File('$_keptArchives/amnezia-libxray-$tag.zip');
    final Uri archive = Uri.https(
      'github.com',
      '/$repository/archive/refs/tags/$tag.zip',
    );
    final List<int> bytes;
    if (kept.existsSync()) {
      stdout.writeln('Using ${kept.path}');
      bytes = kept.readAsBytesSync();
    } else {
      stdout.writeln('Downloading $archive');
      bytes = await _download(archive);
    }
    final String digest = _hex((await Sha256().hash(bytes)).bytes);
    if (digest != expected) {
      fail(
        'The archive hashes to $digest, not $expected. Nothing was written.',
      );
    }
    _unpack(bytes, work);
    if (!sources.existsSync()) {
      fail('The archive did not unpack into ${sources.path}');
    }
    marker.writeAsStringSync(provenance);
  }

  final String path =
      Platform.environment['PATH'] ?? Platform.environment['Path'] ?? '';
  final Map<String, String> environment = <String, String>{
    'GOBIN': absolute('$workRoot/bin'),
    'PATH': '${absolute('$workRoot/bin')}$_pathSeparator$path',
  };

  stdout.writeln('Pinning $xrayCoreModule $xrayCoreVersion');
  await prepareXrayCore(
    go: go,
    module: sources,
    version: xrayCoreVersion,
    workRoot: workRoot,
    environment: environment,
  );
  _curateWrapper(sources);
  await run(
    go,
    <String>[
      'mod',
      'edit',
      '-require=$_xrayProbeModule@v0.0.0',
      '-replace=$_xrayProbeModule=../../../server/xrayprobe',
      '-require=$_dpiProbeModule@v0.0.0',
      // Relative, as the router's: the workspace refuses two spellings.
      '-replace=$_dpiProbeModule=../../../server/dpiprobe',
      '-require=$_dpiModule@v0.0.0',
      '-replace=$_dpiModule=../../../server/dpi',
      '-require=$_netkitModule@v0.0.0',
      '-replace=$_netkitModule=../../../server/netkit',
    ],
    directory: sources,
    environment: environment,
  );
  await run(
    go,
    <String>['mod', 'tidy'],
    directory: sources,
    environment: environment,
  );
  await assertNoSing(go: go, module: sources, environment: environment);

  _dropGeoData(sources);

  return sources;
}

/// Android's XRay traffic and fallback depend on `XrayUplink` and
/// `XrayDownlink`.
const Set<String> _keptWrapperFunctions = <String>{
  'RunXray',
  'RunXrayOnTun',
  'OpenXrayProbe',
  'ProbeXray',
  'CancelXrayProbe',
  'ReachServer',
  'XrayAnswers',
  'XrayResolverAnswers',
  'XrayLookup',
  'ValidateXray',
  'StopXray',
  'SwapOutbounds',
  'XrayVersion',
  'XrayUplink',
  'XrayDownlink',
  'XrayInboundUplink',
  'XrayKeyShare',
  'XrayListenRefused',
  'XrayBypassCounts',
  'ForgetXrayBypassCounts',
  'ExplainRoute',
  'SetConnectedSubnets',
};

/// Kept and dropped alike: a tag that adds or renames one fails the check.
const Set<String> _upstreamWrapperFunctions = <String>{
  'CutGeoData',
  'LoadGeoData',
  'Ping',
  'QueryStats',
  'CustomUUID',
  'TestXray',
  'RunXray',
  'StopXray',
  'XrayVersion',
};

/// gomobile binds every exported function, and the linker keeps its imports.
const List<String> _droppedWrapperFiles = <String>[
  'main/main.go',
  'tun2socks_wrapper.go',
  'xray_wrapper_android.go',
  'nodep_wrapper.go',
  'nodep/clash.go',
  'nodep/measure.go',
  'nodep/port.go',
  'nodep/share.go',
  'nodep/subscription.go',
  'nodep/vmess.go',
  'nodep/xray_json.go',
  'xray/geo.go',
  'xray/geo_cut.go',
  'xray/ping.go',
  'xray/stats.go',
  'xray/uuid.go',
  'xray/validation.go',
];

void _curateWrapper(Directory sources) {
  File('${sources.path}/xray/counters.go').writeAsStringSync(_countersSource);
  File('${sources.path}/xray/explain.go').writeAsStringSync(_explainSource);
  File('${sources.path}/xray/tun.go').writeAsStringSync(_tunSource);
  File('${sources.path}/xray/probe.go').writeAsStringSync(_probeSource);
  File('${sources.path}/xray/validate.go').writeAsStringSync(_validateSource);
  File('${sources.path}/xray/swap.go').writeAsStringSync(_swapSource);
  File('${sources.path}/xray/process.go').writeAsStringSync(_processSource);
  File('${sources.path}/xray/process_android.go')
      .writeAsStringSync(_processAndroidSource);
  File('${sources.path}/xray/bypass.go').writeAsStringSync(_bypassSource);
  File('${sources.path}/nodep/memory.go').writeAsStringSync(_memorySource);

  // The core names its components itself, and an older copy names a registry.
  final File entry = File('${sources.path}/xray/xray.go');
  entry.writeAsStringSync(
    entry.readAsStringSync().replaceFirst(
      RegExp(
        r'\t_ "github\.com/(?:xtls/xray-core/main/distro/all'
        r'|amnezia-vpn/amnezia-libxray/xray/registry)"\n',
      ),
      '',
    ),
  );
  final Directory registry = Directory('${sources.path}/xray/registry');
  if (registry.existsSync()) registry.deleteSync(recursive: true);

  final File wrapper = File('${sources.path}/xray_wrapper.go');
  final String written = wrapper.readAsStringSync();
  final Set<String> declared = RegExp(
    r'^func ([A-Z]\w*)\(',
    multiLine: true,
  ).allMatches(written).map((match) => match.group(1)!).toSet();

  // Only a missing dropped file tells a curated tree apart: the list grows.
  final bool curated = _droppedWrapperFiles.any(
    (String path) => !File('${sources.path}/$path').existsSync(),
  );
  if (curated) {
    final int removed = _removeDroppedFiles(sources);
    if (written == _wrapperSource && removed == 0) {
      stdout.writeln('Wrapper already trimmed');
      return;
    }
    wrapper.writeAsStringSync(_wrapperSource);
    stdout.writeln(
      'Wrapper rewritten to ${_sorted(_keptWrapperFunctions)}, '
      '$removed files removed',
    );
    return;
  }

  if (!_setEquals(declared, _upstreamWrapperFunctions)) {
    fail(
      'xray_wrapper.go exports ${_sorted(declared)}, and this build was '
      'written against ${_sorted(_upstreamWrapperFunctions)}. Read the '
      'difference before raising the wrapper tag.',
    );
  }
  wrapper.writeAsStringSync(_wrapperSource);

  for (final String path in _droppedWrapperFiles) {
    if (!File('${sources.path}/$path').existsSync()) {
      fail('$path is not in this wrapper tag.');
    }
  }

  stdout.writeln(
    'Wrapper trimmed to ${_sorted(_keptWrapperFunctions)}, '
    '${_removeDroppedFiles(sources)} files removed',
  );
}

/// Idempotent: it runs against cached trees too.
int _removeDroppedFiles(Directory sources) {
  int removed = 0;
  for (final String path in _droppedWrapperFiles) {
    final File file = File('${sources.path}/$path');
    if (!file.existsSync()) continue;
    file.deleteSync();
    removed++;
  }
  return removed;
}

/// gomobile packs `assets/` whole: a cached tree would add 23 MB of tables.
void _dropGeoData(Directory sources) {
  for (final String name in <String>['assets', 'geo-index', 'dat']) {
    final Directory directory = Directory('${sources.path}/$name');
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
      stdout.writeln('Dropped $name of an earlier build');
    }
  }
  final File marker = File('${sources.path}/geo-trimmed-with.txt');
  if (marker.existsSync()) marker.deleteSync();
}

const String _wrapperSource = '''
// libXray is an Xray wrapper focusing on improving the experience of Xray-core
// mobile development.
//
// Trimmed by tool/xray_sources.dart to what the Kotlin module calls.
package libXray

import (
\t"bytes"
\t"errors"
\t"net"
\t"net/netip"
\t"os"
\t"runtime"
\t"strings"
\t"sync"
\t"time"

\t"github.com/amnezia-vpn/amnezia-libxray/nodep"
\t"github.com/amnezia-vpn/amnezia-libxray/xray"
\t"github.com/xtls/xray-core/app/router"
\txnet "github.com/xtls/xray-core/common/net"
\t"github.com/xtls/xray-core/proxy/tun"
\t"github.com/xtls/xray-core/transport/internet/reality"
\t"verqis.local/netkit/crashes"
\t"verqis.local/netkit/localnet"
\t"verqis.local/xrayprobe/dials"
)

// The instance the counters are read from is a package variable of `xray`,
// written when the core starts and cleared when it stops. Every entry point
// that touches it goes through this lock, which is what makes reading the
// counters from the statistics loop safe while the tunnel is being taken down.
var (
\ttunnel  sync.RWMutex
\trunning bool
\t// Read through [XrayListenRefused]: gomobile hands an error over as text only.
\tlistenRefused bool
\t// What [SwapOutbounds] weighs a document against, nil while no core runs.
\trunningDocument []byte
)

// Run Xray instance.
// datDir means the dir which geosite.dat and geoip.dat are in.
// configPath means the config.json file path.
// maxMemory means the soft memory limit of golang.
//
// The collection before the start is not housekeeping. The core keeps every set
// it has loaded in a weak map keyed by the file name, and the tables under that
// name are downloaded by the application and replaced while this process lives:
// without it a session raised right after an update is handed the sets of the
// file that was replaced.
func RunXray(datDir string, configPath string, maxMemory int64) (answer string) {
\ttunnel.Lock()
\tdefer tunnel.Unlock()
\tdefer crashes.CaughtText(&answer)
\truntime.GC()
\treality.ForgetKeyShare()
\tdials.Install()
\tdocument := documentAt(configPath)
\terr := xray.RunXrayShaped(datDir, configPath, maxMemory, document)
\trunning = err == nil
\tlistenRefused = refusedListening(err)
\trunningDocument = nil
\tif running {
\t\trunningDocument = document
\t} else {
\t\t// Upstream leaves a core that failed halfway holding what it opened.
\t\t_ = xray.StopXray()
\t}
\treturn nodep.WrapError(err)
}

// documentAt is read before the core starts, while the file is there. An
// unreadable one is none, which the next swap answers with a restart.
func documentAt(configPath string) []byte {
\tdocument, err := os.ReadFile(configPath)
\tif err != nil {
\t\treturn nil
\t}
\treturn document
}

// XrayListenRefused is whether the last start failed because a listener of the
// document did not open: a port taken between the app's check and the start is
// not the server's fault.
func XrayListenRefused() bool {
\ttunnel.RLock()
\tdefer tunnel.RUnlock()
\treturn listenRefused
}

func refusedListening(err error) bool {
\tvar refused *net.OpError
\treturn errors.As(err, &refused) && refused.Op == "listen"
}

// What a [FlowOwner] answers of a flow. FlowAdmittedLocally is an app kept off
// the network with [local] true: the flow leaves past the tunnel or nowhere.
const (
	FlowRefused         = 0
	FlowAdmitted        = 1
	FlowAdmittedLocally = 2
)

// FlowOwner judges a new flow on the interface by the application behind it,
// the same contract as the AmneziaWG router's Owner. [network] is "tcp" or
// "udp", [local] whether the LAN bypass takes the flow past the tunnel.
type FlowOwner interface {
	Admit(network, sourceIP string, sourcePort int, targetIP string, targetPort int, local bool) int
}

// ProcessNamer names the package behind a new flow on the interface for the
// process rules of the document, empty where the system names none.
type ProcessNamer interface {
	Name(network, sourceIP string, sourcePort int, targetIP string, targetPort int) string
}

// Run Xray on the VPN interface fd belongs to, sized mtu, through the tun
// inbound the document names. The descriptor stays the caller's: stopping the
// core leaves it open, so the core can be raised on it again. A nil owner
// gates nothing, and with a nil namer no process rule matches.
func RunXrayOnTun(datDir string, configPath string, maxMemory int64, fd int32, mtu int32, owner FlowOwner, namer ProcessNamer) (answer string) {
	tunnel.Lock()
	defer tunnel.Unlock()
	defer crashes.CaughtText(&answer)
	runtime.GC()
	reality.ForgetKeyShare()
	dials.Install()
	tun.SetAdmit(admitBy(owner))
	xray.SetProcessNamer(nameBy(namer))
	document := documentAt(configPath)
	err := xray.RunXrayOnTun(datDir, configPath, maxMemory, int(fd), uint32(mtu), document)
	running = err == nil
	listenRefused = refusedListening(err)
	runningDocument = nil
	if running {
		runningDocument = document
	} else {
		tun.SetAdmit(nil)
		xray.SetProcessNamer(nil)
	}
	return nodep.WrapError(err)
}

// OutboundsDiffer is the answer of [SwapOutbounds] to a document that differs
// from the running one beyond its outbounds: only a restart of the core takes it.
const OutboundsDiffer = "the documents differ beyond their outbounds"

// FlowsDropped is the answer of [SwapOutbounds] that replaced an outbound
// relaying its flows over one connection, which ended them.
const FlowsDropped = "replaced, and the flows of a shared connection ended"

// Replace in the running core the outbounds the document changes, the inbounds,
// the admission of flows and the counters by tag kept: empty when replaced,
// [FlowsDropped], [OutboundsDiffer], or an error that left the core as it ran.
func SwapOutbounds(document []byte) (answer string) {
	tunnel.Lock()
	defer tunnel.Unlock()
	defer crashes.CaughtText(&answer)
	if !running {
		return "no core runs"
	}
	// The bytes are the caller's array, released once this returns.
	next := bytes.Clone(document)
	// Ahead of the swap, so a replaced outbound dials with its set from the first flow.
	if err := xray.Reshape(next); err != nil {
		return nodep.WrapError(err)
	}
	swapped, dropped, err := xray.SwapOutbounds(runningDocument, next)
	if err != nil {
		_ = xray.Reshape(runningDocument)
	}
	if errors.Is(err, xray.ErrBeyondOutbounds) {
		return OutboundsDiffer
	}
	if err != nil {
		return nodep.WrapError(err)
	}
	runningDocument = next
	if swapped > 0 {
		// A replaced outbound may lead to another server, whose handshake is not the last one's.
		reality.ForgetKeyShare()
	}
	if dropped {
		return FlowsDropped
	}
	return ""
}

func admitBy(owner FlowOwner) tun.Admit {
	if owner == nil {
		return nil
	}
	return func(network string, source, target xnet.Destination, local bool) tun.Admission {
		switch owner.Admit(network, source.Address.String(), int(source.Port),
			target.Address.String(), int(target.Port), local) {
		case FlowAdmitted:
			return tun.Admitted
		case FlowAdmittedLocally:
			return tun.AdmittedLocally
		default:
			return tun.Refused
		}
	}
}

func nameBy(namer ProcessNamer) xray.NameProcess {
	if namer == nil {
		return nil
	}
	return func(network, sourceIP string, sourcePort uint16, targetIP string, targetPort uint16) string {
		return namer.Name(network, sourceIP, int(sourcePort), targetIP, int(targetPort))
	}
}

// Stop Xray instance, and the flows it was relaying: the core's own stop
// leaves them running.
func StopXray() (answer string) {
\ttunnel.Lock()
\tdefer tunnel.Unlock()
\tdefer crashes.CaughtText(&answer)
\trunning = false
\trunningDocument = nil
\ttun.SetAdmit(nil)
\txray.SetProcessNamer(nil)
\txray.Unshape()
\terr := xray.StopXray()
\tdials.CloseStopped()
\treturn nodep.WrapError(err)
}

// What the DPI bypass did to the handshakes of the session so far, as JSON:
// the totals and the stages by path and set.
func XrayBypassCounts() string {
\treturn xray.BypassCounts()
}

// Start the bypass counts of a new session: the counts outlive a core, which a
// live change restarts.
func ForgetXrayBypassCounts() {
\txray.ForgetBypassCounts()
}

// Xray's version.
func XrayVersion() string {
\treturn xray.XrayVersion()
}

// Bytes the core has sent through the named outbound since it started.
//
// The tag is the one the client wrote into the document — `proxy` for what
// goes through the server, `direct` for what deliberately does not — so the
// two pairs of counters the application shows come from here and nowhere else.
func XrayUplink(tag string) int64 {
\ttunnel.RLock()
\tdefer tunnel.RUnlock()
\tif !running {
\t\treturn 0
\t}
\treturn xray.Traffic(tag, false)
}

// What the newest REALITY handshake of the session agreed on: 0 none yet,
// 1 X25519MLKEM768, 2 a classical group.
func XrayKeyShare() int32 {
\treturn int32(reality.LastKeyShare())
}

// Bytes the core has received through the named outbound since it started.
func XrayDownlink(tag string) int64 {
\ttunnel.RLock()
\tdefer tunnel.RUnlock()
\tif !running {
\t\treturn 0
\t}
\treturn xray.Traffic(tag, true)
}

// Bytes applications put into the named inbound since the core started. The
// outbound counters stay at zero until the server has been dialled, so this is
// what tells a dead server from an idle session.
func XrayInboundUplink(tag string) int64 {
\ttunnel.RLock()
\tdefer tunnel.RUnlock()
\tif !running {
\t\treturn 0
\t}
\treturn xray.InboundUplink(tag)
}

// The number ProbeXray runs under and CancelXrayProbe ends it by, from any
// thread and at any time; CancelXrayProbe also forgets a number never probed.
func OpenXrayProbe() int64 {
\treturn xray.OpenProbe()
}

// Ask each document of the JSON array for the probe page on a core of its own
// that nothing listens on: a JSON array of answers in their order, each under
// timeoutMillis, atOnce cores together. A freezeHost asks that host past the
// freeze threshold instead. The running session is not touched, and neither
// is the lock around it. A cancelled probe is an error, not its answers.
func ProbeXray(id int64, documents string, timeoutMillis int32, atOnce int32, freezeHost string) (_ string, failure error) {
\tdefer crashes.Caught(&failure)
\treturn xray.ProbeAll(id, documents, time.Duration(timeoutMillis)*time.Millisecond, int(atOnce), freezeHost)
}

func CancelXrayProbe(id int64) {
\txray.CancelProbe(id)
}

// Say how far a connection to a server gets: open each of the JSON array doors,
// host and port, and greet the entrance of document unless it is empty, each
// step under timeoutMillis. It runs under a number of OpenXrayProbe and leaves
// the running session alone.
func ReachServer(id int64, doors string, document string, timeoutMillis int32) (_ string, failure error) {
\tdefer crashes.Caught(&failure)
\treturn xray.Reach(id, doors, document, time.Duration(timeoutMillis)*time.Millisecond)
}

// Whether the running core gets the probe page back through any of its
// outbounds named in the comma-separated tags within timeoutMillis. A long
// upload and a server that stopped answering read alike on the counters; this
// tells them apart. The probe runs outside the lock, so a stop does not wait
// for it.
func XrayAnswers(tags string, timeoutMillis int32) bool {
	tunnel.RLock()
	instance := xray.Running()
	if !running {
		instance = nil
	}
	tunnel.RUnlock()
	if instance == nil {
		return false
	}
	return xray.AnswersThrough(instance, tags, time.Duration(timeoutMillis)*time.Millisecond)
}

// Whether the resolver at address answers through the running core's outbounds
// named in the comma-separated tags within timeoutMillis, over UDP when
// datagram is set. An error is no core to ask, which says nothing about the
// resolver.
func XrayResolverAnswers(tags string, address string, timeoutMillis int32, datagram bool) (_ bool, failure error) {
	defer crashes.Caught(&failure)
	tunnel.RLock()
	instance := xray.Running()
	if !running {
		instance = nil
	}
	tunnel.RUnlock()
	if instance == nil {
		return false, errors.New("no core runs")
	}
	return xray.ResolverAnswersThrough(instance, tags, address, time.Duration(timeoutMillis)*time.Millisecond, datagram)
}

// What the resolver at address says about name through the running core's
// outbounds named in the comma-separated tags within timeoutMillis, as the
// JSON of one resolver's side. An error is no core to ask.
func XrayLookup(tags string, name string, address string, timeoutMillis int32) (_ string, failure error) {
	defer crashes.Caught(&failure)
	tunnel.RLock()
	instance := xray.Running()
	if !running {
		instance = nil
	}
	tunnel.RUnlock()
	if instance == nil {
		return "", errors.New("no core runs")
	}
	return xray.LookupThrough(instance, tags, name, address, time.Duration(timeoutMillis)*time.Millisecond)
}

// Build document the way a session would, starting nothing: empty for a
// document the core takes, otherwise the JSON of the part it refused.
func ValidateXray(document string) (_ string, failure error) {
	defer crashes.Caught(&failure)
	return xray.Validate(document)
}

// Where the running core sends a connection named name to each of the
// comma-separated addresses, as the JSON the client reads. Empty while no core
// runs.
func ExplainRoute(name string, addresses string) (_ string, failure error) {
\ttunnel.RLock()
\tdefer tunnel.RUnlock()
\tdefer crashes.Caught(&failure)
\tif !running {
\t\treturn "", nil
\t}
\treturn xray.Explain(name, addresses)
}

// Name the networks the rule of the connected local networks holds in, one CIDR
// a line: the link addresses of the networks under the interface, masked to
// their subnets here, and the networks behind a gateway. Process-wide, so it
// may come before the core starts; an unreadable entry changes nothing.
func SetConnectedSubnets(list string) (answer string) {
\tdefer crashes.CaughtText(&answer)
\tvar addresses []netip.Prefix
\tfor _, entry := range strings.Fields(list) {
\t\taddress, err := netip.ParsePrefix(entry)
\t\tif err != nil {
\t\t\treturn nodep.WrapError(err)
\t\t}
\t\taddresses = append(addresses, address)
\t}
\trouter.SetConnectedSubnets(localnet.Subnets(addresses))
\treturn ""
}
''';

/// A forced collection per start of the core would pile up on live changes.
const String _memorySource = '''
// Written by tool/xray_sources.dart. The soft limit of the core's heap.
package nodep

import "runtime/debug"

// InitForceFree sets the soft limit of the Go heap. The interval is not read:
// a collection forced on a timer runs whether or not the heap grew.
func InitForceFree(maxMemory int64, interval int) {
\tdebug.SetMemoryLimit(maxMemory)
}
''';

/// gomobile passes no slices.
const String _explainSource = '''
// Written by tool/xray_sources.dart. The router of the running core, asked
// where a connection would go.
package xray

import (
\t"encoding/json"
\t"errors"
\t"net/netip"
\t"strings"

\t"github.com/xtls/xray-core/app/router"
\troutingsession "github.com/xtls/xray-core/app/router/session"
\txnet "github.com/xtls/xray-core/common/net"
\t"github.com/xtls/xray-core/common/session"
)

type route struct {
\tAddress  string `json:"address,omitempty"`
\tOutbound string `json:"outbound"`
\tRuleTag  string `json:"ruleTag,omitempty"`
\tMatched  bool   `json:"matched"`
}

const explainedPort = 443

// Explain asks the router the dispatcher asks, with the context sniffing
// builds: the address is the target and the name the target of routing.
func Explain(name string, addresses string) (string, error) {
\tif coreServer == nil {
\t\treturn "", nil
\t}
\trules := coreServer.Router
\tif rules == nil {
\t\treturn "", errors.New("the core has no router")
\t}
\tfallback := ""
\tif handler := coreServer.Outbound.GetDefaultHandler(); handler != nil {
\t\tfallback = handler.Tag()
\t}

\tvar targets []netip.Addr
\tfor _, value := range strings.Split(addresses, ",") {
\t\tif address, err := netip.ParseAddr(strings.TrimSpace(value)); err == nil {
\t\t\ttargets = append(targets, address.Unmap())
\t\t}
\t}
\troutes := make([]route, 0, len(targets)+1)
\tif len(targets) == 0 {
\t\troutes = append(routes, pick(rules, fallback, name, netip.Addr{}))
\t}
\tfor _, address := range targets {
\t\troutes = append(routes, pick(rules, fallback, name, address))
\t}
\tanswer, err := json.Marshal(struct {
\t\tEngine       string  `json:"engine"`
\t\tExplanations []route `json:"explanations"`
\t}{"xray", routes})
\treturn string(answer), err
}

func pick(rules *router.Router, fallback string, name string, address netip.Addr) route {
\tnamed := xnet.TCPDestination(xnet.DomainAddress(name), explainedPort)
\ttarget := &session.Outbound{Target: named}
\tanswer := route{Outbound: fallback}
\tif address.IsValid() {
\t\ttarget.Target = xnet.TCPDestination(xnet.IPAddress(address.AsSlice()), explainedPort)
\t\tif name != "" {
\t\t\ttarget.RouteTarget = named
\t\t}
\t\tanswer.Address = address.String()
\t}
\tpicked, err := rules.PickRoute(&routingsession.Context{
\t\tOutbound: target,
\t\tContent:  &session.Content{Protocol: "tls"},
\t})
\tif err != nil {
\t\treturn answer
\t}
\tanswer.Outbound = picked.GetOutboundTag()
\tanswer.RuleTag = picked.GetRuleTag()
\tanswer.Matched = true
\treturn answer
}
''';

/// The patched `infra/conf` has no `tun` parser.
const String _tunSource = '''
// Written by tool/xray_sources.dart. The core raised on the VPN interface.
package xray

import (
	"context"
	"fmt"
	"os"
	"runtime/debug"
	"slices"
	"strconv"
	"strings"

	"github.com/xtls/xray-core/app/proxyman"
	"github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/platform"
	"github.com/xtls/xray-core/common/serial"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf"
	confserial "github.com/xtls/xray-core/infra/conf/serial"
	"github.com/xtls/xray-core/proxy"
	"github.com/xtls/xray-core/proxy/tun"
	"google.golang.org/protobuf/proto"
)

// The service reads no interface through the core, so the patched table leaves
// the inbound out and only this wrapper links it.
func init() {
	core.ProxyInbounds[serial.GetMessageType((*tun.Config)(nil))] = core.ProxyInboundCreator{
		NewConfig: func() proto.Message { return new(tun.Config) },
		Build: func(ctx context.Context, config proto.Message) (proxy.Inbound, error) {
			built, ok := config.(*tun.Config)
			if !ok {
				return nil, fmt.Errorf("a tun inbound of %T", config)
			}
			return tun.New(ctx, built)
		},
	}
}

// RunXrayOnTun is RunXray with the tun inbound of the document reading fd and
// the bypass sets of document, the same file read once, in force.
func RunXrayOnTun(datDir string, configPath string, maxMemory int64, fd int, mtu uint32, document []byte) error {
	InitEnv(datDir)
	if maxMemory > 0 {
		setMaxMemory(maxMemory)
	}
	config, err := loadOnTun(configPath, mtu)
	if err != nil {
		return err
	}
	// Read by the inbound when it starts rather than when it is built.
	if err = os.Setenv(platform.TunFdKey, strconv.Itoa(fd)); err != nil {
		return err
	}
	instance, release, err := raise(config, document)
	if err != nil {
		return err
	}
	coreServer = instance
	holdShaping(release)
	debug.FreeOSMemory()
	return nil
}

func loadOnTun(configPath string, mtu uint32) (*core.Config, error) {
	file, err := os.Open(configPath)
	if err != nil {
		return nil, err
	}
	defer file.Close()
	document, err := confserial.DecodeJSONConfig(file)
	if err != nil {
		return nil, err
	}

	inbounds := slices.Clone(document.InboundConfigs)
	tunAt, tuns := -1, 0
	for at, inbound := range inbounds {
		if strings.EqualFold(inbound.Protocol, "tun") {
			tunAt, tuns = at, tuns+1
		}
	}
	if tuns != 1 {
		return nil, fmt.Errorf("the document names %d tun inbounds, and the session reads one interface", tuns)
	}
	tunConfig := inbounds[tunAt]
	inbounds[tunAt] = standIn(tunConfig)
	document.InboundConfigs = inbounds

	config, err := document.Build()
	if err != nil {
		return nil, err
	}
	inbound, err := tunInbound(tunConfig, mtu)
	if err != nil {
		return nil, err
	}
	config.Inbound[tunAt] = inbound
	return config, nil
}

// standIn holds the tun inbound's place through Build, whose checks read the
// inbounds: FakeDNS warns of a sniffing it cannot see. Built, never started.
func standIn(tun conf.InboundDetourConfig) conf.InboundDetourConfig {
	return conf.InboundDetourConfig{
		Protocol:       "socks",
		Tag:            tun.Tag,
		ListenOn:       &conf.Address{Address: net.LocalHostIP},
		PortList:       &conf.PortList{Range: []conf.PortRange{{From: 1, To: 1}}},
		SniffingConfig: tun.SniffingConfig,
	}
}

func tunInbound(inbound conf.InboundDetourConfig, mtu uint32) (*core.InboundHandlerConfig, error) {
	receiver := &proxyman.ReceiverConfig{}
	if inbound.SniffingConfig != nil {
		sniffing, err := inbound.SniffingConfig.Build()
		if err != nil {
			return nil, fmt.Errorf("the sniffing of the tun inbound: %w", err)
		}
		receiver.SniffingSettings = sniffing
	}
	return &core.InboundHandlerConfig{
		Tag:              inbound.Tag,
		ReceiverSettings: serial.ToTypedMessage(receiver),
		ProxySettings:    serial.ToTypedMessage(&tun.Config{MTU: mtu}),
	}, nil
}
''';

/// The sanitizing is done in Kotlin. gomobile passes no slices.
const String _probeSource = r'''
// Written by tool/xray_sources.dart. XRay entrances asked for a page through
// one core.
package xray

import (
	"context"
	"encoding/json"
	"errors"
	"net/netip"
	"strings"
	"time"

	"github.com/xtls/xray-core/core"
	"verqis.local/xrayprobe"
)

// Running is the session's core, nil while none runs; read under the
// wrapper's lock.
func Running() *core.Instance { return coreServer }

// AnswersThrough asks the page through the outbounds of instance named in
// tags, comma-separated, and answers whether any got it back within timeout.
func AnswersThrough(instance *core.Instance, tags string, timeout time.Duration) bool {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	_, err := xrayprobe.AskRunning(ctx, instance, strings.Split(tags, ","))
	return err == nil
}

// ResolverAnswersThrough asks the resolver at address, on 53, through the
// outbounds of instance named in tags, comma-separated, within timeout.
func ResolverAnswersThrough(instance *core.Instance, tags string, address string, timeout time.Duration, datagram bool) (bool, error) {
	resolver, err := netip.ParseAddr(address)
	if err != nil {
		return false, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	return xrayprobe.ResolverAnswers(ctx, instance, strings.Split(tags, ","), netip.AddrPortFrom(resolver, 53), datagram)
}

// LookupThrough asks the resolver at address, on 53, about name through the
// outbounds of instance named in tags, comma-separated, within timeout.
func LookupThrough(instance *core.Instance, tags string, name string, address string, timeout time.Duration) (string, error) {
	resolver, err := netip.ParseAddr(address)
	if err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	side, err := xrayprobe.Lookup(ctx, instance, strings.Split(tags, ","), netip.AddrPortFrom(resolver, 53), name)
	if err != nil {
		return "", err
	}
	encoded, err := json.Marshal(side)
	return string(encoded), err
}

type probeAnswer struct {
	Answered  bool   `json:"answered"`
	RoundTrip int64  `json:"roundTrip,omitempty"`
	Unaskable string `json:"unaskable,omitempty"`
	Frozen    bool   `json:"frozen,omitempty"`
	Silence   string `json:"silence,omitempty"`
}

// probes are the numbers the Kotlin module cancels a probe by from another
// thread: a call into Go cannot be interrupted from the JVM.
var probes xrayprobe.Cancels

func OpenProbe() int64 { return probes.Open() }

func CancelProbe(id int64) { probes.Cancel(id) }

// ProbeAll asks each document of the JSON array, atOnce at a time, and answers
// in their order; a freezeHost asks it past the freeze threshold.
func ProbeAll(id int64, documents string, timeout time.Duration, atOnce int, freezeHost string) (string, error) {
	var list []string
	if err := json.Unmarshal([]byte(documents), &list); err != nil {
		return "", err
	}
	raw := make([][]byte, len(list))
	for index, document := range list {
		raw[index] = []byte(document)
	}
	ctx, done := probes.Start(id)
	defer done()
	elapsed, failures := xrayprobe.ProbeAll(ctx, raw, timeout, atOnce, freezeHost)
	if err := ctx.Err(); err != nil {
		return "", err
	}
	answers := make([]probeAnswer, len(list))
	for index, err := range failures {
		switch {
		case err == nil:
			answers[index] = probeAnswer{Answered: true, RoundTrip: elapsed[index].Milliseconds()}
		case errors.Is(err, xrayprobe.ErrFrozen):
			answers[index] = probeAnswer{Frozen: true}
		case errors.Is(err, xrayprobe.ErrNoAnswer):
			answers[index] = probeAnswer{Silence: xrayprobe.Silence(err)}
		case errors.Is(err, xrayprobe.ErrInvalidDocument):
			answers[index] = probeAnswer{Unaskable: "document"}
		default:
			answers[index] = probeAnswer{Unaskable: "core"}
		}
	}
	encoded, err := json.Marshal(answers)
	return string(encoded), err
}

type reachAnswer struct {
	Doors    []xrayprobe.Door    `json:"doors,omitempty"`
	Greeting *xrayprobe.Greeting `json:"greeting,omitempty"`
}

// Reach opens each of the JSON array doors and greets the entrance of document
// unless it is empty. No greeting is an entrance with no TLS over TCP.
func Reach(id int64, doors string, document string, timeout time.Duration) (string, error) {
	var list []string
	if err := json.Unmarshal([]byte(doors), &list); err != nil {
		return "", err
	}
	ctx, done := probes.Start(id)
	defer done()
	answer := reachAnswer{Doors: xrayprobe.Knock(ctx, list, timeout)}
	if document != "" {
		greeting, err := xrayprobe.Greet(ctx, []byte(document), timeout)
		switch {
		case err == nil:
			answer.Greeting = &greeting
		case !errors.Is(err, xrayprobe.ErrNoGreeting):
			return "", err
		}
	}
	if err := ctx.Err(); err != nil {
		return "", err
	}
	encoded, err := json.Marshal(answer)
	return string(encoded), err
}
''';

/// The sanitizing is done in Kotlin.
const String _validateSource = '''
// Written by tool/xray_sources.dart. A document built the way a session
// would build it, with nothing started.
package xray

import (
	"encoding/json"

	"verqis.local/xrayprobe/validate"
)

func Validate(document string) (string, error) {
	refused := validate.Document([]byte(document))
	if refused == nil {
		return "", nil
	}
	encoded, err := json.Marshal(refused)
	return string(encoded), err
}
''';

/// A restart would drop every flow for a change of the outbounds alone.
const String _swapSource = r'''
// Written by tool/xray_sources.dart. The outbounds of the running core
// replaced in place, its inbounds and the flows they relay left running.
package xray

import (
	"errors"

	"verqis.local/xrayprobe/swap"
)

// ErrBeyondOutbounds is a document only a restart takes.
var ErrBeyondOutbounds = swap.ErrBeyondOutbounds

// SwapOutbounds puts every outbound next changes against running in place of
// its namesake in the running core, all of them or none, counts them and
// answers whether flows ended with them.
func SwapOutbounds(running, next []byte) (swapped int, dropped bool, err error) {
	if coreServer == nil {
		return 0, false, errors.New("no core runs")
	}
	plan, err := swap.Compare(running, next)
	if err != nil {
		return 0, false, err
	}
	return plan.Apply(coreServer)
}
''';

const String _processSource = r'''
// Written by tool/xray_sources.dart. The package behind a flow, named by the
// application for the process rules of the running document.
package xray

import (
	"sync/atomic"

	"github.com/xtls/xray-core/common/net"
)

// NameProcess answers the package behind a flow, empty where none is named.
type NameProcess func(network, sourceIP string, sourcePort uint16, targetIP string, targetPort uint16) string

var processNamer atomic.Pointer[NameProcess]

// SetProcessNamer gives the core's finder the namer of the session, nil for none.
func SetProcessNamer(name NameProcess) {
	if name == nil {
		processNamer.Store(nil)
		return
	}
	processNamer.Store(&name)
}

// findProcess has the shape of the core's Android finder. The pid and the path
// stay empty, a package is all a process rule on Android names.
func findProcess(network, sourceIP string, sourcePort uint16, targetIP string, targetPort uint16) (int, string, string, error) {
	name := processNamer.Load()
	if name == nil {
		return 0, "", "", net.ErrNotLocal
	}
	owner := (*name)(network, sourceIP, sourcePort, targetIP, targetPort)
	if owner == "" {
		// The one error the router does not log for every flow it asks about.
		return 0, "", "", net.ErrNotLocal
	}
	return 0, owner, "", nil
}
''';

/// The core declares the registration on Android alone, and the tests run on
/// the host.
const String _processAndroidSource = r'''
//go:build android

// Written by tool/xray_sources.dart.
package xray

import "github.com/xtls/xray-core/common/net"

func init() {
	net.RegisterAndroidProcessFinder(findProcess)
}
''';

const String _countersSource = '''
// Written by tool/xray_sources.dart. The counters the client shows and the
// fallback chain decides on.
package xray

// Traffic is what the core counted for one outbound tag, in bytes since the
// instance started. Zero when nothing counted: no instance, or a config that
// did not ask for the counters.
func Traffic(tag string, downlink bool) int64 {
\tif coreServer == nil {
\t\treturn 0
\t}
\tdirection := "uplink"
\tif downlink {
\t\tdirection = "downlink"
\t}
\t// The name `app/proxyman/outbound` registers the counter under. A tag the
\t// document never used simply has no counter, which is zero rather than an
\t// error: the direct outbound of a config with no rules is exactly that.
\tcounter := coreServer.Stats.GetCounter("outbound>>>" + tag + ">>>traffic>>>" + direction)
\tif counter == nil {
\t\treturn 0
\t}
\treturn counter.Value()
}

// InboundUplink is what came in through one inbound tag; zero for a document
// that did not ask for inbound counters.
func InboundUplink(tag string) int64 {
\tif coreServer == nil {
\t\treturn 0
\t}
\tcounter := coreServer.Stats.GetCounter("inbound>>>" + tag + ">>>traffic>>>uplink")
\tif counter == nil {
\t\treturn 0
\t}
\treturn counter.Value()
}
''';

const String _bypassSource = r'''
// Written by tool/xray_sources.dart. The app's DPI bypass engine writes the
// first handshake of what an outbound carrying a set dials.
package xray

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/netip"
	"runtime/debug"
	"strings"
	"sync"

	"github.com/xtls/xray-core/common/cmdarg"
	"github.com/xtls/xray-core/common/errors"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/transport/internet"
	"verqis.local/dpi"
	"verqis.local/xrayprobe"
)

// The marks a stage is counted under: the sites of the direct outbound, or the
// server an entrance dials.
const (
	markSites  = "policy"
	markServer = "server"
)

type shapedOutbound struct {
	strategy dpi.Strategy
	mark     string
}

type shaping struct {
	outbounds map[string]shapedOutbound
	counted   bool
}

var (
	shapingAccess sync.RWMutex
	shapings      = map[*core.Instance]*shaping{}
	// sessionStages outlives a core: a live change restarts it within one session.
	sessionStages = &dpi.Stages{}
)

func init() {
	internet.SetFlowShaper(flowShaper{})
	// A probe asks the session's own document, and a cut handshake is part of what it asks.
	xrayprobe.Raised = func(instance *core.Instance, document []byte) func() {
		release, err := Shape(instance, document, false)
		if err != nil {
			report(err.Error())
			return nil
		}
		return release
	}
}

// Shape lets the sets document writes into its outbounds act on what instance
// dials until the returned release. Only a counted core adds to [BypassCounts].
func Shape(instance *core.Instance, document []byte, counted bool) (func(), error) {
	outbounds, err := strategiesOf(document)
	if err != nil {
		return nil, err
	}
	if len(outbounds) == 0 {
		return func() {}, nil
	}
	entry := &shaping{outbounds: outbounds, counted: counted}
	shapingAccess.Lock()
	shapings[instance] = entry
	shapingAccess.Unlock()
	return func() {
		shapingAccess.Lock()
		defer shapingAccess.Unlock()
		// A swap registers the same core again, and the earlier release must not undo it.
		if shapings[instance] == entry {
			delete(shapings, instance)
		}
	}, nil
}

func strategiesOf(document []byte) (map[string]shapedOutbound, error) {
	if len(document) == 0 {
		return nil, nil
	}
	var parsed struct {
		Outbounds []struct {
			Tag      string          `json:"tag"`
			Protocol string          `json:"protocol"`
			Strategy json.RawMessage `json:"verqisDpi"`
		} `json:"outbounds"`
	}
	if err := json.Unmarshal(document, &parsed); err != nil {
		return nil, err
	}
	outbounds := map[string]shapedOutbound{}
	for _, outbound := range parsed.Outbounds {
		if len(outbound.Strategy) == 0 || outbound.Tag == "" {
			continue
		}
		strategy, err := dpi.ParseStrategy(outbound.Strategy)
		if err != nil {
			return nil, fmt.Errorf("the bypass set of the outbound %s: %w", outbound.Tag, err)
		}
		mark := markServer
		if strings.EqualFold(outbound.Protocol, "freedom") {
			mark = markSites
		}
		outbounds[outbound.Tag] = shapedOutbound{strategy: strategy, mark: mark}
	}
	return outbounds, nil
}

type flowShaper struct{}

func (flowShaper) Stream(ctx context.Context, tag string, conn net.Conn) net.Conn {
	outbound, stages, ok := shapedFor(ctx, tag)
	if !ok || !outbound.strategy.TouchesPayload() {
		return conn
	}
	stage := stageOf(stages, conn.RemoteAddr(), "t", outbound.mark)
	stage.Decide()
	name := ""
	if outbound.mark == markSites {
		name = targetName(ctx)
	}
	return dpi.NewConn(conn, outbound.strategy, name, report, stage.Counts())
}

func (flowShaper) Datagram(ctx context.Context, tag string, conn net.Conn) net.Conn {
	outbound, stages, ok := shapedFor(ctx, tag)
	if !ok || outbound.strategy.Datagram.Empty() {
		return conn
	}
	stage := stageOf(stages, conn.RemoteAddr(), "u", outbound.mark)
	stage.Decide()
	// The direct outbound's socket is unconnected and carries every destination of the flow.
	if wrapper, unconnected := conn.(*xnet.PacketConnWrapper); unconnected {
		wrapper.PacketConn = dpi.NewPacketConn(wrapper.PacketConn, outbound.strategy, report, stage.Counts())
		return wrapper
	}
	return dpi.NewDatagramConn(conn, outbound.strategy, nil, report, stage.Counts())
}

func shapedFor(ctx context.Context, tag string) (shapedOutbound, *dpi.Stages, bool) {
	instance := core.FromContext(ctx)
	if instance == nil || tag == "" {
		return shapedOutbound{}, nil, false
	}
	shapingAccess.RLock()
	defer shapingAccess.RUnlock()
	entry := shapings[instance]
	if entry == nil {
		return shapedOutbound{}, nil, false
	}
	outbound, ok := entry.outbounds[tag]
	if !ok {
		return shapedOutbound{}, nil, false
	}
	if !entry.counted {
		return outbound, nil, true
	}
	return outbound, sessionStages, true
}

// stageOf is nil for a core that counts nothing, and a nil stage counts nothing.
func stageOf(stages *dpi.Stages, remote net.Addr, transport, mark string) *dpi.Stage {
	if stages == nil {
		return nil
	}
	family := "4"
	if address, err := netip.ParseAddrPort(remote.String()); err == nil && !address.Addr().Unmap().Is4() {
		family = "6"
	}
	return stages.For(family+transport, mark)
}

// targetName is the site the flow was asked for, empty for an address: the
// engine then measures from the name the handshake carries.
func targetName(ctx context.Context) string {
	outbounds := session.OutboundsFromContext(ctx)
	if len(outbounds) == 0 {
		return ""
	}
	last := outbounds[len(outbounds)-1]
	for _, target := range []xnet.Destination{last.Target, last.OriginalTarget} {
		if target.Address != nil && target.Address.Family().IsDomain() {
			return target.Address.Domain()
		}
	}
	return ""
}

func report(message string) {
	errors.LogInfo(context.Background(), "DPI bypass: ", message)
}

type stageOnTheWire struct {
	Engine string `json:"engine"`
	dpi.StageReport
}

type bypassCounts struct {
	Treated   int64            `json:"treated"`
	Short     int64            `json:"short"`
	LastShort string           `json:"lastShort,omitempty"`
	Stages    []stageOnTheWire `json:"stages,omitempty"`
}

// BypassCounts is what the bypass did to the session's handshakes, as JSON.
func BypassCounts() string {
	shapingAccess.RLock()
	stages := sessionStages
	shapingAccess.RUnlock()
	total := stages.Total()
	counts := bypassCounts{Treated: total.Treated, Short: total.Short}
	if total.LastShort != dpi.ShortNone {
		counts.LastShort = string(total.LastShort)
	}
	for _, stage := range stages.Report() {
		counts.Stages = append(counts.Stages, stageOnTheWire{Engine: "xray", StageReport: stage})
	}
	encoded, err := json.Marshal(counts)
	if err != nil {
		return ""
	}
	return string(encoded)
}

// ForgetBypassCounts starts the counts of a new session.
func ForgetBypassCounts() {
	shapingAccess.Lock()
	sessionStages = &dpi.Stages{}
	shapingAccess.Unlock()
}

// sessionRelease ends the shaping of the session's core, under the wrapper's lock.
var sessionRelease = func() {}

func holdShaping(release func()) {
	sessionRelease()
	sessionRelease = release
}

// Unshape ends the shaping of the session's core.
func Unshape() { holdShaping(func() {}) }

// Reshape puts the sets of document in force on the running core.
func Reshape(document []byte) error {
	if coreServer == nil {
		return errors.New("no core runs")
	}
	release, err := Shape(coreServer, document, true)
	if err != nil {
		return err
	}
	holdShaping(release)
	return nil
}

// RunXrayShaped is upstream's RunXray with the sets of document in force from the first dial.
func RunXrayShaped(datDir string, configPath string, maxMemory int64, document []byte) error {
	InitEnv(datDir)
	if maxMemory > 0 {
		setMaxMemory(maxMemory)
	}
	config, err := core.LoadConfig("json", cmdarg.Arg{configPath})
	if err != nil {
		return err
	}
	instance, release, err := raise(config, document)
	if err != nil {
		return err
	}
	coreServer = instance
	holdShaping(release)
	debug.FreeOSMemory()
	return nil
}

// raise is core.New and Start with the sets of document in force from the first dial.
func raise(config *core.Config, document []byte) (*core.Instance, func(), error) {
	instance, err := core.New(config)
	if err != nil {
		return nil, nil, err
	}
	release, err := Shape(instance, document, true)
	if err != nil {
		_ = instance.Close()
		return nil, nil, err
	}
	if err := instance.Start(); err != nil {
		release()
		// Stopped here: a stack left reading would compete with the next start.
		_ = instance.Close()
		return nil, nil, err
	}
	return instance, release, nil
}
''';

bool _setEquals(Set<String> left, Set<String> right) =>
    left.length == right.length && left.containsAll(right);

String _sorted(Set<String> names) => (names.toList()..sort()).join(', ');

Future<int> _testIn(
  String go,
  String module,
  Map<String, String> tests,
  List<String> packages,
) async {
  final List<File> copied = <File>[
    for (final MapEntry(key: String source, value: String target)
        in tests.entries)
      File(source).copySync('$module/$target'),
  ];
  try {
    final Process test = await Process.start(
      go,
      <String>[...goTest, '-run', 'Verqis', ...packages],
      workingDirectory: module,
      environment: <String, String>{'GOFLAGS': '', 'GOWORK': 'off'},
      mode: ProcessStartMode.inheritStdio,
    );
    return await test.exitCode;
  } finally {
    for (final File file in copied) {
      file.deleteSync();
    }
  }
}

void _checkContainerVersion() {
  final RegExpMatch? release = RegExp(r'XRAY_RELEASE="?(v[0-9.]+)"?')
      .firstMatch(File(containerDockerfile).readAsStringSync());
  if (release?.group(1) != xrayServerRelease) {
    fail(
      '$containerDockerfile installs Xray ${release?.group(1)}, and the server '
      'release is $xrayServerRelease. Set its XRAY_RELEASE to match.',
    );
  }
}

void _unpack(List<int> bytes, Directory into) {
  for (final ArchiveFile entry in ZipDecoder().decodeBytes(bytes)) {
    final String path = '${into.path}/${entry.name}';
    if (!entry.isFile) {
      Directory(path).createSync(recursive: true);
      continue;
    }
    final File file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(entry.readBytes() ?? const <int>[]);
  }
}

final class _Unavailable implements Exception {
  const _Unavailable(this.message);

  final String message;

  @override
  String toString() => message;
}

const int _downloadAttempts = 5;

Future<List<int>> _download(Uri uri) async {
  for (int attempt = 1; ; attempt++) {
    try {
      return await _downloadOnce(uri);
    } on Object catch (error) {
      if (error is! _Unavailable && error is! IOException) rethrow;
      if (attempt == _downloadAttempts) fail('$error');
      stdout.writeln('$error; attempt ${attempt + 1} of $_downloadAttempts');
      await Future<void>.delayed(Duration(seconds: attempt * 5));
    }
  }
}

Future<List<int>> _downloadOnce(Uri uri) async {
  final HttpClient client = HttpClient();
  try {
    Uri current = uri;
    for (int redirect = 0; redirect < 5; redirect++) {
      final HttpClientRequest request = await client.getUrl(current);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, 'verqis-client-tooling');
      final HttpClientResponse response = await request.close();
      final String? location = response.headers.value(
        HttpHeaders.locationHeader,
      );
      if (response.isRedirect && location != null) {
        await response.drain<void>();
        current = current.resolve(location);
        continue;
      }
      if (response.statusCode >= HttpStatus.internalServerError) {
        await response.drain<void>();
        throw _Unavailable('$current answered ${response.statusCode}');
      }
      if (response.statusCode != HttpStatus.ok) {
        fail('$current answered ${response.statusCode}');
      }
      final List<int> bytes = <int>[];
      await for (final List<int> chunk in response) {
        bytes.addAll(chunk);
      }
      return bytes;
    }
    fail('$uri redirected too many times');
  } finally {
    client.close();
  }
}

String get _pathSeparator => Platform.isWindows ? ';' : ':';

String _hex(List<int> bytes) =>
    bytes.map((int byte) => byte.toRadixString(16).padLeft(2, '0')).join();
