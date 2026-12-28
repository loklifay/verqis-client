import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';
import 'package:win32/win32.dart' show GetLastError;

import '../../core/ip/subnet.dart';
import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('leak');

/// What requests sent toward the server from the network's own address met.
enum LeakProbeOutcome {
  /// The machine refused every one before it left.
  refused,

  /// A request left the machine: a router on the way answered it, or, on
  /// Linux, the stack let it out.
  left,

  /// Nothing came back and nothing was refused.
  unanswered,

  /// No request could be sent.
  unavailable,
}

/// The adapter of the network under the tunnel and its address there.
typedef Uplink = ({String name, InternetAddress address});

typedef LeakProbe = Future<LeakProbeOutcome> Function(
  InternetAddress server,
  Uplink uplink,
);

/// A reply from the first hops proves a request left without reaching the
/// server itself.
const List<int> _leakProbeHops = [1, 2, 3];

const Duration _hopTimeout = Duration(seconds: 2);

/// Null where the kill switch is not this app's to check.
LeakProbe? platformLeakProbe() {
  if (Platform.isWindows) return _probeWindows;
  if (Platform.isLinux) return _probeLinux;
  return null;
}

/// The IPv4 adapter whose address lies in [subnet], as the service names the
/// network under the tunnel.
Future<Uplink?> uplinkIn(String subnet) async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  for (final interface in interfaces) {
    for (final address in interface.addresses) {
      if (cidrContains(subnet, address.address)) {
        return (name: interface.name, address: address);
      }
    }
  }
  return null;
}

/// One request out wins, refused only when every request was.
@visibleForTesting
LeakProbeOutcome leakOutcomeOf(List<LeakProbeOutcome> hops) {
  if (hops.contains(LeakProbeOutcome.left)) {
    return LeakProbeOutcome.left;
  }
  if (hops.isEmpty || hops.contains(LeakProbeOutcome.unavailable)) {
    return LeakProbeOutcome.unavailable;
  }
  if (hops.every((hop) => hop == LeakProbeOutcome.refused)) {
    return LeakProbeOutcome.refused;
  }
  return LeakProbeOutcome.unanswered;
}

/// The datagram's own way out: the filter drops it on the output hook, which
/// the sender hears as EPERM, and `ping` would not tell, since iputils sends
/// through a ping socket and swallows that error.
Future<LeakProbeOutcome> _probeLinux(
  InternetAddress server,
  Uplink uplink,
) async {
  if (server.type != InternetAddressType.IPv4) {
    return LeakProbeOutcome.unavailable;
  }
  final RawDatagramSocket socket;
  try {
    socket = await RawDatagramSocket.bind(uplink.address, 0);
  } on SocketException catch (error) {
    _logger.warning(
      'The probe socket did not open: ${error.osError?.errorCode}',
    );
    return LeakProbeOutcome.unavailable;
  }
  try {
    socket
      ..setRawOption(
        RawSocketOption(
          RawSocketOption.levelSocket,
          _soBindToDevice,
          Uint8List.fromList([...utf8.encode(uplink.name), 0]),
        ),
      )
      ..setRawOption(
        RawSocketOption.fromInt(
          RawSocketOption.levelIPv4,
          _ipTtl,
          _leakProbeHops.first,
        ),
      );
    // Zero is how dart:io reports a datagram the stack refused.
    final sent = socket.send(Uint8List(8), server, _discardPort);
    return sent > 0 ? LeakProbeOutcome.left : LeakProbeOutcome.refused;
  } on SocketException catch (error) {
    _logger.warning('The probe was not sent: ${error.osError?.errorCode}');
    return LeakProbeOutcome.unavailable;
  } finally {
    socket.close();
  }
}

const int _soBindToDevice = 25;
const int _ipTtl = 2;
const int _discardPort = 9;

Future<LeakProbeOutcome> _probeWindows(
  InternetAddress server,
  Uplink uplink,
) async {
  if (server.type != InternetAddressType.IPv4) {
    return LeakProbeOutcome.unavailable;
  }
  final source = _ipAddr(uplink.address);
  final destination = _ipAddr(server);
  final codes = await Isolate.run(() => _sendEchoes(source, destination));
  return leakOutcomeOf([for (final code in codes) _icmpOutcomeOf(code)]);
}

/// `IPAddr` holds the address in network order in a `ULONG`.
int _ipAddr(InternetAddress address) =>
    ByteData.sublistView(Uint8List.fromList(address.rawAddress))
        .getUint32(0, Endian.little);

const int _ipSuccess = 0;
const int _ipRequestTimedOut = 11010;
const int _ipTtlExpiredTransit = 11013;

/// What the stack says when the filtering platform refuses the request.
const int _ipGeneralFailure = 11050;

LeakProbeOutcome _icmpOutcomeOf(int code) => switch (code) {
  _ipSuccess || _ipTtlExpiredTransit => LeakProbeOutcome.left,
  _ipGeneralFailure => LeakProbeOutcome.refused,
  _ipRequestTimedOut => LeakProbeOutcome.unanswered,
  _ => LeakProbeOutcome.unavailable,
};

final class _IpOptionInformation extends Struct {
  @Uint8()
  external int ttl;

  @Uint8()
  external int tos;

  @Uint8()
  external int flags;

  @Uint8()
  external int optionsSize;

  external Pointer<Uint8> optionsData;
}

final DynamicLibrary _iphlpapi = DynamicLibrary.open('iphlpapi.dll');

final int Function() _icmpCreateFile = _iphlpapi
    .lookupFunction<IntPtr Function(), int Function()>('IcmpCreateFile');

final int Function(int) _icmpCloseHandle = _iphlpapi
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'IcmpCloseHandle',
    );

final int Function(
  int,
  int,
  Pointer<Void>,
  Pointer<Void>,
  int,
  int,
  Pointer<Uint8>,
  int,
  Pointer<_IpOptionInformation>,
  Pointer<Uint8>,
  int,
  int,
)
_icmpSendEcho2Ex = _iphlpapi
    .lookupFunction<
      Uint32 Function(
        IntPtr,
        IntPtr,
        Pointer<Void>,
        Pointer<Void>,
        Uint32,
        Uint32,
        Pointer<Uint8>,
        Uint16,
        Pointer<_IpOptionInformation>,
        Pointer<Uint8>,
        Uint32,
        Uint32,
      ),
      int Function(
        int,
        int,
        Pointer<Void>,
        Pointer<Void>,
        int,
        int,
        Pointer<Uint8>,
        int,
        Pointer<_IpOptionInformation>,
        Pointer<Uint8>,
        int,
        int,
      )
    >('IcmpSendEcho2Ex', isLeaf: true);

const int _requestSize = 32;
const int _replySize = 256;

/// The status of each hop: the reply's own, or the last error where none
/// came. A source address binds the request to that adapter, past the tunnel.
List<int> _sendEchoes(int source, int destination) {
  // Resolved ahead, or the lookup itself would clobber the error it reads.
  GetLastError();
  final handle = _icmpCreateFile();
  if (handle == -1) return const [-1];
  final request = calloc<Uint8>(_requestSize);
  final reply = calloc<Uint8>(_replySize);
  final options = calloc<_IpOptionInformation>();
  try {
    final codes = <int>[];
    for (final hop in _leakProbeHops) {
      options.ref.ttl = hop;
      final replies = _icmpSendEcho2Ex(
        handle,
        0,
        nullptr,
        nullptr,
        source,
        destination,
        request,
        _requestSize,
        options,
        reply,
        _replySize,
        _hopTimeout.inMilliseconds,
      );
      final code = replies == 0 ? GetLastError() : reply.cast<Uint32>()[1];
      codes.add(code);
      if (_icmpOutcomeOf(code) == LeakProbeOutcome.left) break;
    }
    return codes;
  } finally {
    calloc
      ..free(options)
      ..free(reply)
      ..free(request);
    _icmpCloseHandle(handle);
  }
}
