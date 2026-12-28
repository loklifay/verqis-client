import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';
import 'package:win32/win32.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import 'nt_file_calls.dart';
import 'service_pipe_owner.dart';

const AppLogger _logger = AppLogger('service');

/// Not `kDebugMode`: that is `package:flutter`, which the console binary lacks.
final bool _assertsAreOn = () {
  var on = false;
  assert(() {
    on = true;
    return true;
  }());
  return on;
}();

/// [read] and [write] are never pending at once: a Windows pipe handle allows
/// a single outstanding operation.
abstract interface class ServiceSocket {
  Future<void> write(String line);

  /// Null once the service is gone.
  Future<String?> read();

  Future<void> close();
}

/// Lines over the named pipe on Windows or the unix socket on Linux.
///
/// The pipe is not opened through `dart:io`: `RandomAccessFile` asks for
/// `GENERIC_WRITE`, which the service denies. Blocking calls run on an isolate.
final class LineServiceSocket implements ServiceSocket {
  LineServiceSocket._(this._stream);

  static const String pipePath = r'\\?\pipe\VerqisService';

  /// The same path `pipe.SocketPath` listens on.
  static const String unixPath = '/run/verqis/service.sock';

  /// Where [connect] goes. A test run points these away from the service
  /// installed on the machine.
  @visibleForTesting
  static String pipeInUse = pipePath;
  @visibleForTesting
  static String unixPathInUse = unixPath;

  static const int _chunkSize = 8192;

  final _ByteStream _stream;

  /// Unread bytes are `[_start, _end)`, lines are cut out in place: rebuilding
  /// the remainder per chunk makes a large log answer quadratic.
  Uint8List _buffer = Uint8List(_chunkSize);
  int _start = 0;
  int _end = 0;

  int _scanned = 0;

  @visibleForTesting
  int get capacity => _buffer.length;

  bool _closed = false;
  bool _reading = false;

  /// Throws [TunnelFailure]: [TunnelFailureReason.serviceUnavailable] with no
  /// service, [TunnelFailureReason.serviceImpostor] when someone else owns the
  /// endpoint.
  static Future<LineServiceSocket> connect() {
    if (Platform.isWindows) return connectPipe();
    if (Platform.isLinux) return connectUnix();
    throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
  }

  static Future<LineServiceSocket> connectPipe({
    @visibleForTesting String? pipe,
    bool? lenient,
  }) async {
    if (!Platform.isWindows) {
      throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
    }
    final (worker, owner) = await _PipeWorker.open(pipe ?? pipeInUse);
    try {
      refuseAnImpostor(owner, lenient: lenient);
    } on TunnelFailure {
      await worker?.close();
      rethrow;
    }
    if (worker == null) {
      _logger.debug('The service pipe did not open: $owner');
      throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
    }
    return LineServiceSocket._(worker);
  }

  /// The owner is the peer's account as the kernel reports it, not the socket
  /// file's: a file left behind by a stopped service can be anyone's.
  static Future<LineServiceSocket> connectUnix({
    @visibleForTesting String? path,
    bool? lenient,
  }) async {
    final Socket socket;
    try {
      socket = await Socket.connect(
        InternetAddress(path ?? unixPathInUse, type: InternetAddressType.unix),
        0,
        timeout: _unixConnectTimeout,
      );
    } on SocketException catch (error) {
      _logger.debug('The service socket did not open: ${error.osError}');
      throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
    }
    try {
      refuseAnImpostor(unixPeerOwner(socket), lenient: lenient);
    } on TunnelFailure {
      socket.destroy();
      rethrow;
    }
    return LineServiceSocket._(_UnixStream(socket));
  }

  static const Duration _unixConnectTimeout = Duration(seconds: 3);

  /// A null [lenient] means asserts decide: a service run by hand is then only
  /// a warning.
  @visibleForTesting
  static void refuseAnImpostor(ServicePipeOwner owner, {bool? lenient}) {
    if (owner == ServicePipeOwner.privileged ||
        owner == ServicePipeOwner.absent ||
        owner == ServicePipeOwner.busy) {
      return;
    }
    if (sessionMayBeWritten(owner, lenient: lenient ?? _assertsAreOn)) {
      _logger.warning('The service pipe is not owned by a service: $owner');
      return;
    }
    _logger.error('The service pipe is held by something else: $owner');
    throw const TunnelFailure(TunnelFailureReason.serviceImpostor);
  }

  @visibleForTesting
  factory LineServiceSocket.over(RandomAccessFile file) =>
      LineServiceSocket._(_FileStream(file));

  @override
  Future<void> write(String line) async {
    if (_closed) {
      throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
    }
    try {
      await _stream.write(utf8.encode('$line\n'));
    } on IOException catch (error, stackTrace) {
      _logger.warning(
        'The service pipe broke while writing',
        error,
        stackTrace,
      );
      throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
    }
  }

  @override
  Future<String?> read() async {
    while (true) {
      if (_closed) return null;
      final line = _takeLine();
      if (line != null) {
        if (_start == _end) _letGo();
        return line;
      }

      _reserve();
      final int read;
      _reading = true;
      try {
        read = await _stream.readInto(_buffer, _end, _buffer.length);
      } on IOException catch (error, stackTrace) {
        _logger.warning(
          'The service pipe broke while reading',
          error,
          stackTrace,
        );
        return null;
      } finally {
        _reading = false;
        if (_closed) await _release();
      }
      if (read <= 0) return null;
      _end += read;
    }
  }

  /// A buffer grown for one large answer, such as the service log, goes back
  /// once the rest fits a quarter of it, so a run of answers near one size
  /// does not reallocate on each.
  void _reserve() {
    final length = _end - _start;
    var fitting = _chunkSize;
    while (fitting - length < _chunkSize) {
      fitting *= 2;
    }
    if (_buffer.length >= fitting * 4) return _moveInto(Uint8List(fitting));
    if (_buffer.length - _end >= _chunkSize) return;
    _moveInto(
      _buffer.length - length >= _chunkSize
          ? _buffer
          : Uint8List(_buffer.length * 2),
    );
  }

  /// The command socket reads nothing between calls, so a buffer grown for an
  /// answer goes with that answer.
  void _letGo() {
    if (_buffer.length >= _chunkSize * 4) _moveInto(Uint8List(_chunkSize));
  }

  void _moveInto(Uint8List target) {
    final length = _end - _start;
    target.setRange(0, length, _buffer, _start);
    _buffer = target;
    _scanned -= _start;
    _start = 0;
    _end = length;
  }

  String? _takeLine() {
    for (var at = _scanned; at < _end; at++) {
      if (_buffer[at] != 0x0a) continue;

      final line = utf8
          .decode(
            Uint8List.sublistView(_buffer, _start, at),
            allowMalformed: true,
          )
          .trimRight();
      _start = at + 1;
      _scanned = _start;
      return line;
    }
    _scanned = _end;
    return null;
  }

  /// The stop signal unblocks whatever operation is in flight and bars the next
  /// one: a read waiting on the handle returns and releases it as it unwinds,
  /// and a write that would otherwise hang is cut loose for the close behind it.
  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _stream.cancelPending();
    if (_reading) {
      // The waiting read returns now and its `finally` releases the handle.
      return;
    }
    await _release();
  }

  Future<void> _release() async {
    try {
      await _stream.close();
    } on IOException catch (error) {
      _logger.debug('The service pipe did not close: $error');
    }
  }
}

abstract interface class _ByteStream {
  Future<int> readInto(Uint8List buffer, int start, int end);

  Future<void> write(Uint8List bytes);

  /// A waiting read then answers as the end of the stream.
  void cancelPending();

  Future<void> close();
}

final class _FileStream implements _ByteStream {
  _FileStream(this._file);

  final RandomAccessFile _file;

  @override
  Future<int> readInto(Uint8List buffer, int start, int end) =>
      _file.readInto(buffer, start, end);

  @override
  Future<void> write(Uint8List bytes) async {
    await _file.writeFrom(bytes);
    await _file.flush();
  }

  @override
  void cancelPending() {}

  @override
  Future<void> close() => _file.close();
}

/// Pulled a chunk at a time, so the line reader drives it as it drives a pipe.
final class _UnixStream implements _ByteStream {
  _UnixStream(this._socket) : _chunks = StreamIterator<Uint8List>(_socket);

  final Socket _socket;
  final StreamIterator<Uint8List> _chunks;
  Uint8List? _rest;

  @override
  Future<int> readInto(Uint8List buffer, int start, int end) async {
    var chunk = _rest;
    _rest = null;
    if (chunk == null) {
      if (!await _chunks.moveNext()) return 0;
      chunk = _chunks.current;
    }
    final taken = min(chunk.length, end - start);
    buffer.setRange(start, start + taken, chunk);
    if (taken < chunk.length) _rest = Uint8List.sublistView(chunk, taken);
    return taken;
  }

  @override
  Future<void> write(Uint8List bytes) async {
    _socket.add(bytes);
    await _socket.flush();
  }

  @override
  void cancelPending() => unawaited(_chunks.cancel());

  @override
  Future<void> close() async {
    await _chunks.cancel();
    _socket.destroy();
  }
}

final class _PipeException implements IOException {
  const _PipeException(this.operation, this.code);

  final String operation;
  final int code;

  @override
  String toString() => 'PipeException: $operation failed with $code';
}

/// Owns the pipe handle and serves commands in order: an int reads up to that
/// many bytes, bytes are written, null closes the handle and ends the isolate.
final class _PipeWorker implements _ByteStream {
  _PipeWorker._(this._commands, this._stop);

  final SendPort _commands;

  /// The address of the worker's stop event. Signalling it from here reaches
  /// the worker at once, a command would wait behind the operation it ends.
  /// Closed after the worker exits, so a reused value is never signalled.
  final int _stop;
  final Queue<Completer<Object?>> _pending = Queue<Completer<Object?>>();
  final Completer<void> _exited = Completer<void>();

  static const String _exitMessage = 'exited';

  /// The worker is null where nothing opened. A failed isolate counts as an
  /// absent pipe, not as a stranger holding it.
  static Future<(_PipeWorker?, ServicePipeOwner)> open(String pipe) async {
    final stop = CreateEvent(nullptr, true, false, null).value;
    if (stop == nullptr) return (null, ServicePipeOwner.absent);
    final replies = ReceivePort();
    final opening = Completer<(SendPort?, ServicePipeOwner)>();
    _PipeWorker? worker;
    replies.listen((message) {
      switch (message) {
        case _exitMessage:
          if (!opening.isCompleted) {
            opening.complete((null, ServicePipeOwner.absent));
          }
          worker?._exit();
          CloseHandle(stop);
          replies.close();
        case [final Object? error, final Object? stack]:
          _logger.warning('The service pipe isolate failed: $error\n$stack');
        case (final SendPort? commands, final int owner)
            when !opening.isCompleted:
          opening.complete((commands, ServicePipeOwner.values[owner]));
        default:
          worker?._answer(message);
      }
    });
    try {
      final isolate = await Isolate.spawn(
        _servePipe,
        (pipe, replies.sendPort, stop.address),
        paused: true,
        debugName: 'service pipe',
      );
      isolate
        ..addErrorListener(replies.sendPort)
        ..addOnExitListener(replies.sendPort, response: _exitMessage);
      if (isolate.pauseCapability case final capability?) {
        isolate.resume(capability);
      }
    } on Object catch (error) {
      _logger.warning('The service pipe got no isolate: $error');
      CloseHandle(stop);
      replies.close();
      return (null, ServicePipeOwner.absent);
    }
    final (commands, owner) = await opening.future;
    if (commands == null) return (null, owner);
    worker = _PipeWorker._(commands, stop.address);
    return (worker, owner);
  }

  void _answer(Object? message) {
    if (_pending.isNotEmpty) _pending.removeFirst().complete(message);
  }

  void _exit() {
    while (_pending.isNotEmpty) {
      _pending.removeFirst().complete(null);
    }
    if (!_exited.isCompleted) _exited.complete();
  }

  Future<Object?> _ask(Object command) {
    if (_exited.isCompleted) return Future<Object?>.value();
    final answer = Completer<Object?>();
    _pending.add(answer);
    _commands.send(command);
    return answer.future;
  }

  @override
  Future<int> readInto(Uint8List buffer, int start, int end) async {
    switch (await _ask(end - start)) {
      case final TransferableTypedData data:
        final bytes = data.materialize().asUint8List();
        buffer.setRange(start, start + bytes.length, bytes);
        return bytes.length;
      case final int code when code != 0:
        throw _PipeException('ReadFile', code);
      default:
        return 0;
    }
  }

  @override
  Future<void> write(Uint8List bytes) async {
    switch (await _ask(TransferableTypedData.fromList([bytes]))) {
      case 0:
        return;
      case final int code:
        throw _PipeException('WriteFile', code);
      default:
        throw const _PipeException('WriteFile', ERROR_BROKEN_PIPE);
    }
  }

  /// Signals the worker to stop. The event unblocks whatever read or write is
  /// in flight and stays set, so an operation not yet begun aborts when issued.
  @override
  void cancelPending() {
    if (_exited.isCompleted) return;
    SetEvent(HANDLE(Pointer<Void>.fromAddress(_stop)));
  }

  @override
  Future<void> close() async {
    if (!_exited.isCompleted) _commands.send(null);
    await _exited.future;
  }
}

/// Its first reply is the command port, null where nothing opened, and the
/// owner. The stop event is the owner's, which signals it to end an operation.
void _servePipe((String, SendPort, int) start) {
  final (pipe, replies, stopAddress) = start;
  final opened = openServicePipe(pipe);
  if (opened.handle == 0) {
    replies.send((null, opened.owner.index));
    return;
  }
  final handle = HANDLE(Pointer<Void>.fromAddress(opened.handle));
  final stop = HANDLE(Pointer<Void>.fromAddress(stopAddress));
  final op = CreateEvent(nullptr, true, false, null).value;
  if (op == nullptr) {
    CloseHandle(handle);
    replies.send((null, opened.owner.index));
    return;
  }
  // [op] is set by the system when the I/O completes, [stop] by the owner.
  final waits = calloc<Pointer<NativeType>>(2);
  waits[0] = op;
  waits[1] = stop;
  final overlapped = calloc<OVERLAPPED>();
  final chunk = calloc<Uint8>(LineServiceSocket._chunkSize);
  final commands = RawReceivePort();
  // Handles belong to the process: an isolate that dies leaves them open.
  void release() {
    CloseHandle(handle);
    CloseHandle(op);
    calloc
      ..free(waits)
      ..free(overlapped)
      ..free(chunk);
    commands.close();
  }

  commands.handler = (Object? command) {
    try {
      switch (command) {
        case final int wanted:
          replies.send(
            _readPipe(
              handle,
              op,
              waits,
              overlapped,
              chunk,
              min(wanted, LineServiceSocket._chunkSize),
            ),
          );
        case final TransferableTypedData data:
          replies.send(
            _writePipe(
              handle,
              op,
              waits,
              overlapped,
              data.materialize().asUint8List(),
            ),
          );
        default:
          release();
      }
    } on Object catch (error, stackTrace) {
      release();
      replies.send(<Object?>['$error', '$stackTrace']);
    }
  };
  replies.send((commands.sendPort, opened.owner.index));
}

/// Issues one overlapped read and waits for it or for the stop signal. Returns
/// the bytes read, 0 when the other end is gone or the read was cancelled, or
/// the Windows error.
Object _readPipe(
  HANDLE handle,
  HANDLE op,
  Pointer<Pointer<NativeType>> waits,
  Pointer<OVERLAPPED> overlapped,
  Pointer<Uint8> chunk,
  int wanted,
) {
  _arm(overlapped, op);
  final status = _settle(
    ntReadFile(handle, overlapped, chunk, wanted),
    handle,
    waits,
    overlapped,
  );
  if (!ntSucceeded(status)) return _ioResult(win32ErrorOf(status));
  final read = overlapped.ref.InternalHigh;
  if (read == 0) return 0;
  // Copied here, before the next read can reuse [chunk].
  return TransferableTypedData.fromList([chunk.asTypedList(read)]);
}

/// Writes all the bytes over one or more overlapped writes. 0 on success, or
/// the Windows error that stopped it — including the cancelled write that a
/// close cuts loose.
int _writePipe(
  HANDLE handle,
  HANDLE op,
  Pointer<Pointer<NativeType>> waits,
  Pointer<OVERLAPPED> overlapped,
  Uint8List bytes,
) {
  final native = calloc<Uint8>(max(bytes.length, 1));
  try {
    native.asTypedList(bytes.length).setAll(0, bytes);
    var written = 0;
    while (written < bytes.length) {
      _arm(overlapped, op);
      final status = _settle(
        ntWriteFile(
          handle,
          overlapped,
          native + written,
          bytes.length - written,
        ),
        handle,
        waits,
        overlapped,
      );
      if (!ntSucceeded(status)) return win32ErrorOf(status);
      final count = overlapped.ref.InternalHigh;
      if (count == 0) {
        return ERROR_BROKEN_PIPE;
      }
      written += count;
    }
    return 0;
  } finally {
    calloc.free(native);
  }
}

/// How an operation that began with [started] ended: at once, or once its
/// event is set or the stop signal cancels it.
int _settle(
  int started,
  HANDLE handle,
  Pointer<Pointer<NativeType>> waits,
  Pointer<OVERLAPPED> overlapped,
) {
  if (started != ntStatusPending) return started;
  if (WaitForMultipleObjects(2, waits, false, INFINITE).value !=
      WAIT_OBJECT_0) {
    CancelIoEx(handle, overlapped);
    WaitForSingleObject(overlapped.ref.hEvent, INFINITE);
  }
  return ntStatusOf(overlapped);
}

/// Clears the overlapped record and points it at the completion event, so one
/// record and one event serve every operation in turn.
void _arm(Pointer<OVERLAPPED> overlapped, HANDLE op) {
  final size = sizeOf<OVERLAPPED>();
  overlapped.cast<Uint8>().asTypedList(size).fillRange(0, size, 0);
  overlapped.ref.hEvent = op;
  ResetEvent(op);
}

/// A broken pipe and a cancelled operation are the end of the stream, not an
/// error: the reader hears them as zero bytes.
int _ioResult(int error) => switch (error) {
  ERROR_BROKEN_PIPE || ERROR_OPERATION_ABORTED => 0,
  _ => error,
};
