// The amneziawg-go copy every AmneziaWG engine is built from.
//
//   dart run tool/awg_engine_patch.dart --check

import 'dart:io';

import 'package:verqis_client/data/install/awg_source_image.dart';

import 'patched_copy.dart';
import 'script_support.dart';

const String awgEngineModule = 'github.com/amnezia-vpn/amneziawg-go/v3';

const String _checkModule = 'android/awgrouter';

const String _serviceWorkRoot = 'build/awg-engine';

/// Raised when only what the server builds without changes.
const int _serviceOnlyRevision = 2;

const Map<String, String> _tests = <String, String>{
  'tool/awg_engine/verqis_test.go': 'device/verqis_test.go',
  'tool/awg_engine/verqis_internal_test.go': 'device/verqis_internal_test.go',
  'tool/awg_engine/verqis_offload_linux_test.go':
      'tun/verqis_offload_linux_test.go',
  'tool/awg_engine/verqis_bind_test.go': 'conn/verqis_bind_test.go',
  'tool/awg_engine/verqis_bind_windows_test.go':
      'conn/verqis_bind_windows_test.go',
  'tool/awg_engine/verqis_bind_linux_test.go': 'conn/verqis_bind_linux_test.go',
};

/// The race shows only under the race detector.
const String _raceTest = 'TestVerqisTimerKeepsAModDuringExpiry';

const List<String> _raisedModules = <String>[
  'golang.org/x/crypto',
  'golang.org/x/net',
  'golang.org/x/sys',
];

/// A caller's -modfile or a workspace above would otherwise be what `go get`
/// edits.
const Map<String, String> _copyOnly = <String, String>{
  'GOFLAGS': '',
  'GOWORK': 'off',
};

/// Nothing imports it, and its requirements alone bring quic-go into go.mod.
const String _outlineDirectory = 'outline';

const String _classifierFile = 'device/receive.go';

const String _upstreamClassifier = '''
func (device *Device) DeterminePacketTypeAndPadding(packet []byte, typeHash []byte) (int, uint32, uint32) {
	var headerBytes [4]byte
	var padding uint32
	var header UintRange
	var expectedSize int

	size := len(packet)
	randomTrailers := device.randomTrailers.Load()

	padding = device.paddings.init.Load()
	header = device.headers.init.Load()
	expectedSize = int(padding) + MessageInitiationSize

	if size == expectedSize || randomTrailers && size > expectedSize {
		applyHash(headerBytes[:], packet[padding:padding+4], typeHash)
		if header.Contains(binary.LittleEndian.Uint32(headerBytes[:])) {
			return MessageInitiationSize, MessageInitiationType, padding
		}
	}

	padding = device.paddings.response.Load()
	header = device.headers.response.Load()
	expectedSize = int(padding) + MessageResponseSize

	if size == expectedSize || randomTrailers && size > expectedSize {
		applyHash(headerBytes[:], packet[padding:padding+4], typeHash)
		if header.Contains(binary.LittleEndian.Uint32(headerBytes[:])) {
			return MessageResponseSize, MessageResponseType, padding
		}
	}

	padding = device.paddings.cookie.Load()
	header = device.headers.cookie.Load()
	expectedSize = int(padding) + MessageCookieReplySize

	if size == expectedSize || randomTrailers && size > expectedSize {
		applyHash(headerBytes[:], packet[padding:padding+4], typeHash)
		if header.Contains(binary.LittleEndian.Uint32(headerBytes[:])) {
			return MessageCookieReplySize, MessageCookieReplyType, padding
		}
	}

	padding = device.paddings.transport.Load()
	header = device.headers.transport.Load()
	expectedSize = int(padding) + MessageTransportSize

	if size >= expectedSize {
		applyHash(headerBytes[:], packet[padding:padding+4], typeHash)
		if header.Contains(binary.LittleEndian.Uint32(headerBytes[:])) {
			return MessageTransportSize, MessageTransportType, padding
		}
	}

	return 0, MessageUnknownType, 0
}
''';

const String _verqisClassifier = '''
func (device *Device) DeterminePacketTypeAndPadding(packet []byte, typeHash []byte) (int, uint32, uint32) {
	size := len(packet)
	randomTrailers := device.randomTrailers.Load()

	transportPadding := device.paddings.transport.Load()
	transport := size >= int(transportPadding)+MessageTransportSize &&
		headerWithin(packet, transportPadding, device.headers.transport.Load(), typeHash)

	for _, handshake := range [...]struct {
		size    int
		kind    uint32
		padding uint32
		header  UintRange
	}{
		{MessageInitiationSize, MessageInitiationType, device.paddings.init.Load(), device.headers.init.Load()},
		{MessageResponseSize, MessageResponseType, device.paddings.response.Load(), device.headers.response.Load()},
		{MessageCookieReplySize, MessageCookieReplyType, device.paddings.cookie.Load(), device.headers.cookie.Load()},
	} {
		expectedSize := int(handshake.padding) + handshake.size
		if size != expectedSize && !(randomTrailers && size > expectedSize) {
			continue
		}
		if !headerWithin(packet, handshake.padding, handshake.header, typeHash) {
			continue
		}
		// Verqis: a transport can fit a handshake by length and header (upstream #186),
		// and with random trailers a response fits an initiation too; mac1 decides.
		if handshake.kind == MessageCookieReplyType {
			if transport {
				continue
			}
		} else if !device.carriesMAC1(packet, handshake.padding, handshake.size, handshake.kind) {
			continue
		}
		return handshake.size, handshake.kind, handshake.padding
	}

	if transport {
		return MessageTransportSize, MessageTransportType, transportPadding
	}
	return 0, MessageUnknownType, 0
}

func headerWithin(packet []byte, padding uint32, header UintRange, typeHash []byte) bool {
	var headerBytes [4]byte
	applyHash(headerBytes[:], packet[padding:padding+4], typeHash)
	return header.Contains(binary.LittleEndian.Uint32(headerBytes[:]))
}

// carriesMAC1 reads the message as RoutineHandshake will. A cookie reply has
// no mac1 and yields to the transport.
func (device *Device) carriesMAC1(packet []byte, padding uint32, size int, kind uint32) bool {
	if kind == MessageCookieReplyType {
		return false
	}
	var message [MessageInitiationSize]byte
	candidate := message[:size]
	copy(candidate, packet[padding:int(padding)+size])
	cip, err := device.HeaderProtectionCipher(packet[:HeaderCipherNonceSize])
	if err != nil {
		return false
	}
	if cip != nil {
		cip.XORKeyStream(candidate, candidate)
	}
	return device.cookieChecker.CheckMAC1(candidate)
}
''';

const String _uapiFile = 'device/uapi.go';

const String _mergeStart = '''
func (d *ipcSetDevice) mergeWithDevice(device *Device) error {
	device.headerProtection.Lock()
	defer device.headerProtection.Unlock()
''';

const String _mergeChecksFirst = '''
func (d *ipcSetDevice) mergeWithDevice(device *Device) error {
	device.headerProtection.Lock()
	defer device.headerProtection.Unlock()

	// Verqis: checked before anything is stored, so a refused set changes nothing.
	if !d.headerProtectionKey.IsZero() {
		paddings := []uint32{d.paddings.init, d.paddings.response, d.paddings.cookie, d.paddings.transport}
		for i, padding := range paddings {
			if padding < HeaderCipherNonceSize {
				return fmt.Errorf("S%d must be at least %d to use header protection, got %d", i+1, HeaderCipherNonceSize, padding)
			}
		}
	}
	if d.junk.min > d.junk.max {
		return fmt.Errorf("jmin (%d) must not be greater than jmax (%d)", d.junk.min, d.junk.max)
	}
''';

const List<String> _lateChecks = <String>[
  '''
	if !d.headerProtectionKey.IsZero() {
		paddings := []uint32{d.paddings.init, d.paddings.response, d.paddings.cookie, d.paddings.transport}
		for i, padding := range paddings {
			if padding < HeaderCipherNonceSize {
				return fmt.Errorf("S%d must be at least %d to use header protection, got %d", i+1, HeaderCipherNonceSize, padding)
			}
		}
	}

''',
  '''
	if d.junk.min > d.junk.max {
		return fmt.Errorf("jmin (%d) must not be greater than jmax (%d)", d.junk.min, d.junk.max)
	}

''',
];

const String _obfFile = 'device/obf.go';

const String _negativeLength = '''
	if length < 0 {
		return 0, fmt.Errorf("length must not be negative, got %d", length)
	}
''';

const String _boundedLength = '''
	if length < 0 {
		return 0, fmt.Errorf("length must not be negative, got %d", length)
	}
	// Verqis: no datagram is longer, and a length in the gigabytes was allocated on every handshake.
	if length > 65535 {
		return 0, fmt.Errorf("length must not exceed 65535, got %d", length)
	}
''';

const String _noiseFile = 'device/noise-protocol.go';

/// wireguard-go 2631ce99, verbatim.
const List<(String, String)> _responseAfterInitiation = <(String, String)>[
  (
    '''
func (device *Device) ConsumeMessageResponse(msg *MessageResponse) *Peer {
''',
    '''
func (device *Device) ConsumeMessageResponse(msg *MessageResponse) (peer *Peer) {
''',
  ),
  (
    '''
	var (
		hash     [blake2s.Size]byte
		chainKey [blake2s.Size]byte
	)

	ok := func() bool {
		// lock handshake state

		handshake.mutex.RLock()
		defer handshake.mutex.RUnlock()

		if handshake.state != handshakeInitiationCreated {
''',
    '''
	var (
		hash           [blake2s.Size]byte
		chainKey       [blake2s.Size]byte
		localEphemeral NoisePrivateKey
	)

	ok := func() bool {
		// lock handshake state

		handshake.mutex.RLock()
		defer handshake.mutex.RUnlock()

		if handshake.state != handshakeInitiationCreated {
''',
  ),
  (
    '''
		mixHash(&hash, &hash, msg.Empty[:])
		return true
	}()

	if !ok {
		return nil
	}

	// update handshake state

	handshake.mutex.Lock()

	handshake.hash = hash
	handshake.chainKey = chainKey
	handshake.remoteIndex = msg.Sender
	handshake.state = handshakeResponseConsumed

	handshake.mutex.Unlock()

	setZero(hash[:])
	setZero(chainKey[:])

	return lookup.peer
}
''',
    '''
		mixHash(&hash, &hash, msg.Empty[:])

		// allow unlocking temporarily
		copy(localEphemeral[:], handshake.localEphemeral[:])

		return true
	}()

	if !ok {
		return nil
	}

	// update handshake state

	handshake.mutex.Lock()
	if handshake.state == handshakeInitiationCreated &&
		handshake.localEphemeral.Equals(localEphemeral) {
		handshake.hash = hash
		handshake.chainKey = chainKey
		handshake.remoteIndex = msg.Sender
		handshake.state = handshakeResponseConsumed
		peer = lookup.peer
	}

	handshake.mutex.Unlock()

	setZero(hash[:])
	setZero(chainKey[:])
	setZero(localEphemeral[:])

	return
}
''',
  ),
];

/// The replay check stands under a lock of its own, so both copies a second
/// channel carries of one initiation passed it and were answered.
const String _initiationTaken = '''
	handshake.mutex.Lock()

	handshake.hash = hash
	handshake.chainKey = chainKey
	handshake.remoteIndex = msg.Sender
	handshake.remoteEphemeral = msg.Ephemeral
''';

const String _initiationTakenOnce = '''
	handshake.mutex.Lock()

	// Verqis: a copy consumed beside this one may have passed the check above too.
	if !timestamp.After(handshake.lastTimestamp) {
		handshake.mutex.Unlock()
		return nil
	}

	handshake.hash = hash
	handshake.chainKey = chainKey
	handshake.remoteIndex = msg.Sender
	handshake.remoteEphemeral = msg.Ephemeral
''';

/// wireguard-go b3bc704e.
const String _ipv6LengthWraps = '''
				length := binary.BigEndian.Uint16(field)
				length += ipv6.HeaderLen
''';

const String _ipv6LengthWide = '''
				length := uint32(binary.BigEndian.Uint16(field))
				length += ipv6.HeaderLen
''';

const String _offloadFile = 'tun/offload_linux.go';

/// The behaviour of wireguard-go ecfc5a8d.
const String _deletedKeepsHeader = '''
				table.deleteAt(item.key, i)
			case coalescePktInvalidCSum:
''';

const String _deletedClearsHeader = '''
				table.deleteAt(item.key, i)
				// The deleted item will not be re-visited in applyTCPCoalesceAccounting,
				// so we must zero the virtioNetHdr.
				clear(bufs[item.bufsIndex][offset-virtioNetHdrLen : offset])
			case coalescePktInvalidCSum:
''';

const String _underLoadWithCookies = '''
			disableCookies := device.disableCookies.Load()
			if !disableCookies && device.IsUnderLoad() {

				// verify MAC2 field

				if !device.cookieChecker.CheckMAC2(elem.packet, elem.endpoint.DstToBytes()) {
					device.SendHandshakeCookie(&elem)
					goto skip
				}

				// check ratelimiter

				if !device.rate.limiter.Allow(elem.endpoint.DstIP()) {
					goto skip
				}
			}
''';

const String _underLoadAlways = '''
			if device.IsUnderLoad() {
				// Verqis: with cookies disabled only the per-source limit stands before the X25519.
				if !device.disableCookies.Load() && !device.cookieChecker.CheckMAC2(elem.packet, elem.endpoint.DstToBytes()) {
					device.SendHandshakeCookie(&elem)
					goto skip
				}
				if !device.rate.limiter.Allow(elem.endpoint.DstIP()) {
					goto skip
				}
			}
''';

const String _countersFile = 'device/verqis_counters.go';

const String _countersSource = '''
// Verqis: what a reading every second takes of each peer, without the allowed
// IPs IpcGetOperation formats beside it.

package device

// PeerCounters is a peer's traffic as IpcGetOperation reports it.
type PeerCounters struct {
	PublicKey         NoisePublicKey
	Endpoint          string
	LastHandshakeNano int64
	Sent              uint64
	Received          uint64
}

// Counters reads every peer under the locks IpcGetOperation takes.
func (device *Device) Counters() []PeerCounters {
	device.ipcMutex.RLock()
	defer device.ipcMutex.RUnlock()
	device.peers.RLock()
	defer device.peers.RUnlock()
	counters := make([]PeerCounters, 0, len(device.peers.keyMap))
	for _, peer := range device.peers.keyMap {
		peer.handshake.mutex.RLock()
		key := peer.handshake.remoteStatic
		peer.handshake.mutex.RUnlock()
		var endpoint string
		peer.endpoint.Lock()
		if peer.endpoint.val != nil {
			endpoint = peer.endpoint.val.DstToString()
		}
		peer.endpoint.Unlock()
		counters = append(counters, PeerCounters{
			PublicKey:         key,
			Endpoint:          endpoint,
			LastHandshakeNano: peer.lastHandshakeNano.Load(),
			Sent:              peer.txBytes.Load(),
			Received:          peer.rxBytes.Load(),
		})
	}
	return counters
}
''';

const String _stdBindFile = 'conn/bind_std.go';

/// The pool hands back an address the other family may have cut to 4 bytes.
const String _addressCopiedFirst = '''
		copy(ua.IP, as16[:])
		ua.IP = ua.IP[:16]
''';

const String _addressWidenedFirst = '''
		// Verqis: an IPv4 send leaves the pooled address 4 bytes long, and the copy stops there.
		ua.IP = ua.IP[:16]
		copy(ua.IP, as16[:])
''';

/// Newer kernels say EMSGSIZE where upstream waits for EINVAL, and the batch is
/// lost: an echo passes in fragments while every transfer crawls.
const String _narrowPathLosesBatch = '''
		if err != nil && offload && errShouldDisableUDPGSO(err) {
''';

const String _narrowPathSentSingly = '''
		// Verqis: the path to this peer alone is narrower than the batch, the others keep theirs.
		if errors.Is(err, syscall.EMSGSIZE) {
			offload = false
			goto retry
		}
		if err != nil && offload && errShouldDisableUDPGSO(err) {
''';

const String _splitLosesControl = '''
			msgs[n].Addr = msg.Addr
			start = end
''';

const String _splitKeepsControl = '''
			msgs[n].Addr = msg.Addr
			// Verqis: the address the packet came to, or a server with several answers from the wrong one.
			msgs[n].NN = copy(msgs[n].OOB, msg.OOB[:msg.NN])
			start = end
''';

const String _peerFile = 'device/peer.go';

const String _sentWhole = '''
	err := peer.device.net.bind.Send(buffers, endpoint)
	if err == nil {
		var totalLen uint64
		for _, b := range buffers {
			totalLen += uint64(len(b))
		}
		peer.txBytes.Add(totalLen)
	}
	return err
}
''';

const String _sentInBatches = '''
	// Verqis: an initiation goes with its I1-I5 and Jc junk, and StdNetBind panics past a batch.
	var withoutGSO error
	for len(buffers) > 0 {
		batch := buffers[:min(len(buffers), conn.IdealBatchSize)]
		buffers = buffers[len(batch):]
		if err := peer.device.net.bind.Send(batch, endpoint); err != nil {
			var disabled conn.ErrUDPGSODisabled
			if len(buffers) == 0 || !errors.As(err, &disabled) || disabled.RetryErr != nil {
				return err
			}
			// The bind has sent this batch again without GSO.
			withoutGSO = err
		}
		var totalLen uint64
		for _, b := range batch {
			totalLen += uint64(len(b))
		}
		peer.txBytes.Add(totalLen)
	}
	return withoutGSO
}
''';

const String _windowsBindFile = 'conn/bind_windows.go';

const String _ringSocket = '''
	bind.sock, err = winrio.Socket(family, windows.SOCK_DGRAM, windows.IPPROTO_UDP)
	if err != nil {
		return nil, err
	}
''';

const String _ringSocketQuiet = '''
	bind.sock, err = winrio.Socket(family, windows.SOCK_DGRAM, windows.IPPROTO_UDP)
	if err != nil {
		return nil, err
	}
	// Verqis: as net does for its UDP sockets. A registered I/O socket refuses SIO_UDP_NETRESET; Receive retries that report.
	var reports, returned uint32
	err = windows.WSAIoctl(bind.sock, windows.SIO_UDP_CONNRESET, (*byte)(unsafe.Pointer(&reports)), uint32(unsafe.Sizeof(reports)), nil, 0, &returned, nil, 0)
	if err != nil {
		return nil, err
	}
''';

const String _oversizeRetried = '''
	if windows.Errno(results[0].Status) == windows.WSAEMSGSIZE {
''';

const String _resetsRetried = '''
	// Verqis: an ICMP report says nothing about the socket, and returning it ended the receive routine for good.
	switch windows.Errno(results[0].Status) {
	case windows.WSAEMSGSIZE, windows.WSAECONNRESET, windows.WSAENETRESET:
''';

Future<void> main(List<String> arguments) async {
  final String mode = arguments.length == 1 ? arguments.single : '';
  if (mode != '--check' && mode != '--server') {
    fail('Usage: dart run tool/awg_engine_patch.dart --check | --server');
  }
  final String copy = await _prepare(
    go: 'go',
    workspace: Directory(_checkModule),
    workRoot: _serviceWorkRoot,
  );
  final Map<String, List<int>> server = await _serverSources(copy);
  if (mode == '--server') {
    _writeServerSources(server);
    return;
  }
  _checkServerSources(server);
  // Copied on every run because the cache marker does not cover the tests.
  for (final MapEntry(key: String source, value: String target)
      in _tests.entries) {
    File(source).copySync('$copy/$target');
  }
  final Process test = await Process.start(
    'go',
    <String>[
      ...goTest,
      '-run',
      'Verqis',
      './device',
      './conn',
      // Upstream's own tests of tun build on Linux alone.
      if (Platform.isLinux) './tun',
    ],
    workingDirectory: copy,
    mode: ProcessStartMode.inheritStdio,
  );
  final int code = await test.exitCode;
  if (code != 0) exit(code);
  if (Platform.isLinux) await _checkTimerRace(copy);
}

/// Linux alone: the detector needs cgo, which Go turns off without a compiler.
Future<void> _checkTimerRace(String copy) async {
  final ProcessResult cgo = await Process.run('go', <String>[
    'env',
    'CGO_ENABLED',
  ], workingDirectory: copy);
  if ('${cgo.stdout}'.trim() != '1') {
    stdout.writeln('$_raceTest not run under -race: no cgo.');
    return;
  }
  final ProcessResult test = await Process.run('go', <String>[
    ...goTest,
    '-race',
    '-v',
    '-run',
    '^$_raceTest\$',
    './device',
  ], workingDirectory: copy);
  stdout.write(test.stdout);
  stderr.write(test.stderr);
  if (test.exitCode != 0) exit(test.exitCode);
  // A pattern that matches nothing passes too.
  if (!'${test.stdout}'.contains('--- PASS: $_raceTest')) {
    fail('$_raceTest did not run.');
  }
}

Future<Map<String, List<int>>> _serverSources(String copy) async {
  final String version = await moduleVersion(
    'go',
    Directory(_checkModule),
    awgEngineModule,
    null,
  );
  if (version != awgGoTag) {
    fail(
      '$_checkModule pins $awgEngineModule $version, the server builds '
      '$awgGoTag: raise awgGoTag with the module.',
    );
  }
  final String upstream = await moduleDirectory(
    'go',
    Directory(_checkModule),
    awgEngineModule,
    null,
  );
  final Map<String, List<int>> changed = <String, List<int>>{
    'LICENSE': File('$upstream/LICENSE').readAsBytesSync(),
  };
  for (final FileSystemEntity entity in Directory(
    copy,
  ).listSync(recursive: true)) {
    if (entity is! File) continue;
    final String relative = entity.path
        .substring(copy.length + 1)
        .replaceAll(r'\', '/');
    final bool source =
        relative.endsWith('.go') && !relative.endsWith('_test.go');
    if (!source && relative != 'go.mod' && relative != 'go.sum') continue;
    if (relative == _countersFile) continue;
    final File original = File('$upstream/$relative');
    final List<int> patched = entity.readAsBytesSync();
    if (original.existsSync() && _same(original.readAsBytesSync(), patched)) {
      continue;
    }
    changed[relative] = patched;
  }
  return changed;
}

void _writeServerSources(Map<String, List<int>> sources) {
  final Directory root = Directory(awgEngineServerRoot);
  if (root.existsSync()) root.deleteSync(recursive: true);
  for (final MapEntry(key: String path, value: List<int> bytes)
      in sources.entries) {
    File('$awgEngineServerRoot/$path')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes);
  }
  stdout.writeln('Wrote ${sources.length} files to $awgEngineServerRoot');
  _checkServerSources(sources);
}

/// The asset, the list the app uploads by and the patch must agree.
void _checkServerSources(Map<String, List<int>> sources) {
  final List<String> expected = sources.keys.toList()..sort();
  final List<String> listed = <String>[...awgEngineServerSources]..sort();
  if (expected.join(',') != listed.join(',')) {
    fail(
      'awgEngineServerSources names ${listed.join(', ')}; the patch changes '
      '${expected.join(', ')}.',
    );
  }
  for (final MapEntry(key: String path, value: List<int> bytes)
      in sources.entries) {
    final File asset = File('$awgEngineServerRoot/$path');
    if (!asset.existsSync() || !_same(asset.readAsBytesSync(), bytes)) {
      fail(
        '$awgEngineServerRoot/$path is not what the patch makes: '
        'dart run tool/awg_engine_patch.dart --server',
      );
    }
  }
}

bool _same(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

Future<Map<String, String>> prepareAwgEngine({
  required String go,
  required Directory workspace,
  required String workRoot,
  Map<String, String>? environment,
}) async => <String, String>{
  awgEngineModule: await _prepare(
    go: go,
    workspace: workspace,
    workRoot: workRoot,
    environment: environment,
  ),
};

Future<void> replaceServiceAwgEngine({
  required Directory service,
  required String modFile,
}) async {
  final Map<String, String> environment = <String, String>{
    'GOFLAGS': '-modfile=$modFile',
  };
  final String copy = await _prepare(
    go: 'go',
    workspace: service,
    workRoot: _serviceWorkRoot,
    environment: environment,
  );
  await runGo(
    'go',
    <String>[
      'mod',
      'edit',
      '-modfile=$modFile',
      '-replace=$awgEngineModule=${copy.replaceAll(r'\', '/')}',
    ],
    service,
    null,
  );
}

Future<String> _prepare({
  required String go,
  required Directory workspace,
  required String workRoot,
  Map<String, String>? environment,
}) async {
  await runGo(
    go,
    <String>['mod', 'download', awgEngineModule],
    workspace,
    environment,
  );
  final List<String> requirements = <String>[
    for (final String module in _raisedModules)
      '$module@${await moduleVersion(go, Directory(_checkModule), module, null)}',
  ];
  return prepareCopy(
    go: go,
    workspace: workspace,
    name: awgEngineModule,
    copy: await copyDirectory(
      go,
      workspace,
      awgEngineModule,
      workRoot,
      'amneziawg-go',
      environment,
    ),
    revision: '$awgEnginePatchRevision.$_serviceOnlyRevision',
    patch: (Directory engine) => _patch(go, engine, requirements),
    forbidden: const <String>[],
    requirements: requirements,
    environment: environment,
  );
}

Future<void> _patch(
  String go,
  Directory engine,
  List<String> requirements,
) async {
  replaceOnce(
    File('${engine.path}/$_classifierFile'),
    _upstreamClassifier,
    _verqisClassifier,
    'amneziawg-go',
  );
  final File uapi = File('${engine.path}/$_uapiFile');
  for (final String check in _lateChecks) {
    replaceOnce(uapi, check, '', 'amneziawg-go');
  }
  replaceOnce(uapi, _mergeStart, _mergeChecksFirst, 'amneziawg-go');
  replaceOnce(
    File('${engine.path}/$_obfFile'),
    _negativeLength,
    _boundedLength,
    'amneziawg-go',
  );
  final File noise = File('${engine.path}/$_noiseFile');
  for (final (String before, String after) in <(String, String)>[
    ..._responseAfterInitiation,
    (_initiationTaken, _initiationTakenOnce),
  ]) {
    replaceOnce(noise, before, after, 'amneziawg-go');
  }
  replaceOnce(
    File('${engine.path}/$_classifierFile'),
    _ipv6LengthWraps,
    _ipv6LengthWide,
    'amneziawg-go',
  );
  replaceOnce(
    File('${engine.path}/$_offloadFile'),
    _deletedKeepsHeader,
    _deletedClearsHeader,
    'amneziawg-go',
  );
  replaceOnce(
    File('${engine.path}/$_classifierFile'),
    _underLoadWithCookies,
    _underLoadAlways,
    'amneziawg-go',
  );
  replaceOnce(
    File('${engine.path}/$_stdBindFile'),
    _addressCopiedFirst,
    _addressWidenedFirst,
    'amneziawg-go',
  );
  replaceOnce(
    File('${engine.path}/$_stdBindFile'),
    _narrowPathLosesBatch,
    _narrowPathSentSingly,
    'amneziawg-go',
  );
  replaceOnce(
    File('${engine.path}/$_stdBindFile'),
    _splitLosesControl,
    _splitKeepsControl,
    'amneziawg-go',
  );
  replaceOnce(
    File('${engine.path}/$_peerFile'),
    _sentWhole,
    _sentInBatches,
    'amneziawg-go',
  );
  final File windowsBind = File('${engine.path}/$_windowsBindFile');
  replaceOnce(windowsBind, _ringSocket, _ringSocketQuiet, 'amneziawg-go');
  replaceOnce(windowsBind, _oversizeRetried, _resetsRetried, 'amneziawg-go');
  final File counters = File('${engine.path}/$_countersFile');
  if (counters.existsSync()) {
    fail('amneziawg-go has $_countersFile of its own now.');
  }
  counters.writeAsStringSync(_countersSource);
  Directory('${engine.path}/$_outlineDirectory').deleteSync(recursive: true);
  await runGo(go, <String>['get', ...requirements], engine, _copyOnly);
  await runGo(go, <String>['mod', 'tidy'], engine, _copyOnly);
}
