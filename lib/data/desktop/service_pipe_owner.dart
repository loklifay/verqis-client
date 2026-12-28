import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';
import 'package:win32/win32.dart';

import '../../core/logging/app_logger.dart';
import 'nt_file_calls.dart';

const AppLogger _logger = AppLogger('service');

enum ServicePipeOwner {
  /// LocalSystem or Administrators on Windows, root on Linux, as the installed
  /// service runs.
  privileged,

  /// A squatter in a shipped build, or `verqis-service run` started by hand
  /// during development.
  unprivileged,

  absent,

  /// The call failed. Refused: nothing says who is on the other end.
  unknown,

  /// Every instance stayed busy past the wait. Nothing was opened, so nothing
  /// is written, and it reads as a service that does not answer, not as an
  /// impostor.
  busy,
}

/// [lenient] is a build with asserts, where the service is often run by hand.
/// [ServicePipeOwner.absent] passes: the open then fails with a better message.
bool sessionMayBeWritten(ServicePipeOwner owner, {required bool lenient}) =>
    switch (owner) {
      ServicePipeOwner.privileged ||
      ServicePipeOwner.absent ||
      ServicePipeOwner.busy => true,
      ServicePipeOwner.unprivileged || ServicePipeOwner.unknown => lenient,
    };

/// Not `GENERIC_WRITE`: its `FILE_APPEND_DATA` is the right to create a pipe
/// instance. `GENERIC_READ` brings the `READ_CONTROL` the owner check needs.
final int _pipeAccess = GENERIC_READ | FILE_WRITE_DATA;

const int _fileNotFound = 2;
const int _pathNotFound = 3;
const int _pipeBusy = 231;

const int _seFileObject = 1;
const int _ownerSecurityInformation = 0x00000001;
const int _winLocalSystemSid = 22;
const int _winBuiltinAdministratorsSid = 26;
const int _securityMaxSidSize = 68;

const int _busyWaitMilliseconds = 1000;

/// The listener keeps one free instance, and a wait wakes every waiter at
/// once, so a burst of connections takes several rounds.
const Duration _busyPatience = Duration(seconds: 3);

final DynamicLibrary _advapi32 = DynamicLibrary.open('advapi32.dll');

final int Function(
  Pointer<Void>,
  int,
  int,
  Pointer<Pointer<Void>>,
  Pointer<Pointer<Void>>,
  Pointer<Pointer<Void>>,
  Pointer<Pointer<Void>>,
  Pointer<Pointer<Void>>,
)
_getSecurityInfo = _advapi32
    .lookupFunction<
      Uint32 Function(
        Pointer<Void>,
        Int32,
        Uint32,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Void>>,
      ),
      int Function(
        Pointer<Void>,
        int,
        int,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Void>>,
        Pointer<Pointer<Void>>,
      )
    >('GetSecurityInfo');

final int Function(int, Pointer<Void>, Pointer<Void>, Pointer<Uint32>)
_createWellKnownSid = _advapi32
    .lookupFunction<
      Int32 Function(Int32, Pointer<Void>, Pointer<Void>, Pointer<Uint32>),
      int Function(int, Pointer<Void>, Pointer<Void>, Pointer<Uint32>)
    >('CreateWellKnownSid');

final int Function(Pointer<Void>, Pointer<Void>) _equalSid = _advapi32
    .lookupFunction<
      Int32 Function(Pointer<Void>, Pointer<Void>),
      int Function(Pointer<Void>, Pointer<Void>)
    >('EqualSid');

final int Function(Pointer<Utf16>, int) _waitNamedPipe =
    DynamicLibrary.open('kernel32.dll').lookupFunction<
      Int32 Function(Pointer<Utf16>, Uint32),
      int Function(Pointer<Utf16>, int)
    >('WaitNamedPipeW');

/// The owner is read off the handle that carries the session: anyone may
/// create the name while the service is stopped, but not as LocalSystem or
/// Administrators. [handle] is an address, 0 when nothing opened.
typedef OpenedPipe = ({int handle, ServicePipeOwner owner});

OpenedPipe openServicePipe(
  String path, {
  @visibleForTesting Duration patience = _busyPatience,
}) {
  if (!Platform.isWindows) {
    return (handle: 0, owner: ServicePipeOwner.absent);
  }
  final name = path.toNativeUtf16();
  try {
    final waited = Stopwatch()..start();
    var opened = _open(path);
    while (opened.error == _pipeBusy && waited.elapsed < patience) {
      final left = (patience - waited.elapsed).inMilliseconds;
      _waitNamedPipe(name, min(max(left, 1), _busyWaitMilliseconds));
      opened = _open(path);
    }
    final handle = opened.handle;
    if (handle == 0) {
      return (
        handle: 0,
        owner: switch (opened.error) {
          _fileNotFound || _pathNotFound => ServicePipeOwner.absent,
          _pipeBusy => ServicePipeOwner.busy,
          final int error => _unknown('the pipe did not open: $error'),
        },
      );
    }
    return (handle: handle, owner: _ownerOf(Pointer<Void>.fromAddress(handle)));
  } finally {
    calloc.free(name);
  }
}

/// Opened for overlapped I/O: the worker that owns the handle cancels a read or
/// write in flight through an event it waits on, which a synchronous handle
/// cannot do without a race. The server may identify the caller, not act as it.
({int handle, int error}) _open(String path) =>
    ntOpenPipe(path, access: _pipeAccess);

ServicePipeOwner _ownerOf(Pointer<Void> handle) {
  final owner = calloc<Pointer<Void>>();
  final descriptor = calloc<Pointer<Void>>();
  try {
    final status = _getSecurityInfo(
      handle,
      _seFileObject,
      _ownerSecurityInformation,
      owner,
      nullptr,
      nullptr,
      nullptr,
      descriptor,
    );
    if (status != 0) return _unknown('the owner could not be read: $status');
    if (owner.value == nullptr) return _unknown('the pipe has no owner');
    final privileged =
        _isWellKnown(owner.value, _winLocalSystemSid) ||
        _isWellKnown(owner.value, _winBuiltinAdministratorsSid);
    return privileged
        ? ServicePipeOwner.privileged
        : ServicePipeOwner.unprivileged;
  } finally {
    if (descriptor.value != nullptr) LocalFree(HLOCAL(descriptor.value));
    calloc.free(descriptor);
    calloc.free(owner);
  }
}

bool _isWellKnown(Pointer<Void> sid, int wellKnown) {
  final known = calloc<Uint8>(_securityMaxSidSize);
  final size = calloc<Uint32>()..value = _securityMaxSidSize;
  try {
    if (_createWellKnownSid(wellKnown, nullptr, known.cast(), size) == 0) {
      return false;
    }
    return _equalSid(sid, known.cast()) != 0;
  } finally {
    calloc.free(known);
    calloc.free(size);
  }
}

ServicePipeOwner _unknown(String reason) {
  _logger.warning('The service pipe kept its owner to itself: $reason');
  return ServicePipeOwner.unknown;
}

/// Linux values. The reply is the peer's pid, uid and gid as three `int`s.
const int _soPeerCred = 17;
const int _peerCredentialsSize = 12;

/// Root is the account the installed service runs as.
ServicePipeOwner unixPeerOwner(Socket socket) {
  try {
    final credentials = socket.getRawOption(
      RawSocketOption(
        RawSocketOption.levelSocket,
        _soPeerCred,
        Uint8List(_peerCredentialsSize),
      ),
    );
    final uid = ByteData.sublistView(credentials).getUint32(4, Endian.host);
    return uid == 0
        ? ServicePipeOwner.privileged
        : ServicePipeOwner.unprivileged;
  } on SocketException catch (error) {
    return _unknown('the peer was not named: ${error.osError}');
  }
}
