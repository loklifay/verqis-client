import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

// File calls whose outcome is their return value, an NTSTATUS: the kernel32
// ones report failure through the thread's last error, which the Dart VM may
// overwrite before it is read — on the first run of a call site, or under load.

const int ntStatusPending = 0x00000103;

/// Success and informational statuses, a warning or an error fails.
bool ntSucceeded(int status) => status < 0x80000000;

/// The Windows error the kernel32 call would have reported.
int win32ErrorOf(int status) => _rtlNtStatusToDosError(status);

/// The final status of an operation started on [overlapped], once its event
/// is set: the record's head is the I/O status block the system fills.
int ntStatusOf(Pointer<OVERLAPPED> overlapped) =>
    overlapped.ref.Internal & 0xFFFFFFFF;

/// Starts a read into [buffer] as `ReadFile` does with [overlapped], whose
/// event is set when it ends: [ntStatusPending], or how it ended at once.
int ntReadFile(
  Pointer handle,
  Pointer<OVERLAPPED> overlapped,
  Pointer<Uint8> buffer,
  int length,
) => _ntReadFile(
  handle,
  overlapped.ref.hEvent,
  nullptr,
  nullptr,
  overlapped,
  buffer,
  length,
  _offsetOf(overlapped),
  nullptr,
);

/// [ntReadFile]'s counterpart for `WriteFile`.
int ntWriteFile(
  Pointer handle,
  Pointer<OVERLAPPED> overlapped,
  Pointer<Uint8> buffer,
  int length,
) => _ntWriteFile(
  handle,
  overlapped.ref.hEvent,
  nullptr,
  nullptr,
  overlapped,
  buffer,
  length,
  _offsetOf(overlapped),
  nullptr,
);

/// Opens a pipe as `CreateFile` does with `OPEN_EXISTING`,
/// `FILE_FLAG_OVERLAPPED` and `SECURITY_IDENTIFICATION`: the server may
/// identify the caller but not act as it. Returns the handle or the error.
({int handle, int error}) ntOpenPipe(String path, {required int access}) =>
    using((arena) {
      final ntPath = _ntPathOf(path);
      final name = arena<_UnicodeString>();
      name.ref
        ..length = ntPath.length * 2
        ..maximumLength = ntPath.length * 2 + 2
        ..buffer = ntPath.toNativeUtf16(allocator: arena);
      final quality = arena<_QualityOfService>();
      quality.ref
        ..length = sizeOf<_QualityOfService>()
        ..impersonationLevel = _securityIdentification
        ..contextTrackingMode = 0
        ..effectiveOnly = 0;
      final attributes = arena<_ObjectAttributes>();
      attributes.ref
        ..length = sizeOf<_ObjectAttributes>()
        ..rootDirectory = nullptr
        ..objectName = name
        ..attributes = _objCaseInsensitive
        ..securityDescriptor = nullptr
        ..securityQualityOfService = quality;
      final handle = arena<Pointer>();
      final status = _ntOpenFile(
        handle,
        access | SYNCHRONIZE | FILE_READ_ATTRIBUTES,
        attributes,
        arena<OVERLAPPED>(),
        FILE_SHARE_READ | FILE_SHARE_WRITE,
        _fileNonDirectoryFile,
      );
      if (!ntSucceeded(status)) return (handle: 0, error: win32ErrorOf(status));
      return (handle: handle.value.address, error: ERROR_SUCCESS);
    });

/// What `CreateFile` makes of a device path.
String _ntPathOf(String path) =>
    path.startsWith(r'\\?\') || path.startsWith(r'\\.\')
    ? '\\??\\${path.substring(4)}'
    : path;

/// The `Offset` pair after the status block, as `ReadFile` passes it.
Pointer<Int64> _offsetOf(Pointer<OVERLAPPED> overlapped) =>
    (overlapped.cast<Uint8>() + 2 * sizeOf<IntPtr>()).cast<Int64>();

const int _securityIdentification = 1;
const int _objCaseInsensitive = 0x40;
const int _fileNonDirectoryFile = 0x40;

final class _UnicodeString extends Struct {
  @Uint16()
  external int length;

  @Uint16()
  external int maximumLength;

  external Pointer<Utf16> buffer;
}

final class _QualityOfService extends Struct {
  @Uint32()
  external int length;

  @Int32()
  external int impersonationLevel;

  @Uint8()
  external int contextTrackingMode;

  @Uint8()
  external int effectiveOnly;
}

final class _ObjectAttributes extends Struct {
  @Uint32()
  external int length;

  external Pointer rootDirectory;

  external Pointer<_UnicodeString> objectName;

  @Uint32()
  external int attributes;

  external Pointer securityDescriptor;

  external Pointer<_QualityOfService> securityQualityOfService;
}

final DynamicLibrary _ntdll = DynamicLibrary.open('ntdll.dll');

typedef _TransferNative = Uint32 Function(
  Pointer,
  Pointer,
  Pointer,
  Pointer,
  Pointer<OVERLAPPED>,
  Pointer<Uint8>,
  Uint32,
  Pointer<Int64>,
  Pointer<Uint32>,
);
typedef _Transfer = int Function(
  Pointer,
  Pointer,
  Pointer,
  Pointer,
  Pointer<OVERLAPPED>,
  Pointer<Uint8>,
  int,
  Pointer<Int64>,
  Pointer<Uint32>,
);

final _Transfer _ntReadFile = _ntdll.lookupFunction<_TransferNative, _Transfer>(
  'NtReadFile',
);

final _Transfer _ntWriteFile = _ntdll
    .lookupFunction<_TransferNative, _Transfer>('NtWriteFile');

final int Function(
  Pointer<Pointer>,
  int,
  Pointer<_ObjectAttributes>,
  Pointer<OVERLAPPED>,
  int,
  int,
)
_ntOpenFile = _ntdll
    .lookupFunction<
      Uint32 Function(
        Pointer<Pointer>,
        Uint32,
        Pointer<_ObjectAttributes>,
        Pointer<OVERLAPPED>,
        Uint32,
        Uint32,
      ),
      int Function(
        Pointer<Pointer>,
        int,
        Pointer<_ObjectAttributes>,
        Pointer<OVERLAPPED>,
        int,
        int,
      )
    >('NtOpenFile');

final int Function(int) _rtlNtStatusToDosError = _ntdll
    .lookupFunction<Uint32 Function(Uint32), int Function(int)>(
      'RtlNtStatusToDosError',
    );
