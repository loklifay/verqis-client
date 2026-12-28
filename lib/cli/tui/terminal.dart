import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

abstract interface class TuiConsole {
  int get columns;

  int get rows;

  Stream<TuiPress> get keys;

  void draw(List<String> lines);

  void close();
}

/// Puts the console into full-screen mode and restores it on close, Ctrl+C
/// included.
final class Terminal implements TuiConsole {
  Terminal._(this._restoreInput, this._restoreOutput);

  /// Null when output is not a terminal.
  static Terminal? open() {
    if (!stdout.hasTerminal) return null;
    final input = _consoleMode(STD_INPUT_HANDLE);
    final output = _consoleMode(STD_OUTPUT_HANDLE);
    final terminal = Terminal._(input, output);

    stdin
      ..echoMode = false
      ..lineMode = false;
    if (output != null) {
      _setConsoleMode(
        STD_OUTPUT_HANDLE,
        output | _enableVirtualTerminalProcessing | _enableProcessedOutput,
      );
    }
    // Ctrl+C arrives as a key, and VT input stays off to keep key codes.
    if (input != null) _setConsoleMode(STD_INPUT_HANDLE, 0);
    terminal._write('$_alternateScreenOn$_hideCursor');
    return terminal;
  }

  static const String _escape = '\x1b';
  static const String _alternateScreenOn = '$_escape[?1049h';
  static const String _alternateScreenOff = '$_escape[?1049l';
  static const String _hideCursor = '$_escape[?25l';
  static const String _showCursor = '$_escape[?25h';

  static const int _enableProcessedOutput = 0x0001;
  static const int _enableVirtualTerminalProcessing = 0x0004;

  /// Polled because `ReadConsoleInput` would block this isolate.
  static const Duration _pollEvery = Duration(milliseconds: 16);

  /// `EventType` of a key, and the two Ctrl bits of `dwControlKeyState`.
  static const int _keyEvent = 0x0001;
  static const int _controlPressed = 0x000C;

  final int? _restoreInput;
  final int? _restoreOutput;
  bool _closed = false;

  @override
  int get columns => stdout.hasTerminal ? stdout.terminalColumns : 80;

  @override
  int get rows => stdout.hasTerminal ? stdout.terminalLines : 24;

  /// Console events on Windows carry the key code. Elsewhere only escape
  /// sequences arrive.
  @override
  Stream<TuiPress> get keys => Platform.isWindows
      ? _consoleKeys()
      : stdin.transform(const _KeyDecoder().cast<List<int>, TuiPress>());

  /// One write, or the eye catches the frame in between.
  @override
  void draw(List<String> lines) {
    final frame = StringBuffer('$_escape[H');
    for (var index = 0; index < rows; index += 1) {
      frame
        ..write(index < lines.length ? lines[index] : '')
        ..write('$_escape[K');
      if (index < rows - 1) frame.write('\r\n');
    }
    _write(frame.toString());
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _write('$_showCursor$_alternateScreenOff');
    try {
      stdin
        ..lineMode = true
        ..echoMode = true;
    } on StdinException {
      // The console is already gone.
    }
    if (_restoreInput != null) {
      _setConsoleMode(STD_INPUT_HANDLE, _restoreInput);
    }
    if (_restoreOutput != null) {
      _setConsoleMode(STD_OUTPUT_HANDLE, _restoreOutput);
    }
  }

  void _write(String text) => stdout.write(text);

  Stream<TuiPress> _consoleKeys() {
    late final StreamController<TuiPress> presses;
    Timer? poll;
    presses = StreamController<TuiPress>(
      onListen: () {
        poll = Timer.periodic(_pollEvery, (_) {
          if (_closed) return;
          for (final press in _readConsoleKeys()) {
            presses.add(press);
          }
        });
      },
      onCancel: () => poll?.cancel(),
    );
    return presses.stream;
  }

  static List<TuiPress> _readConsoleKeys() {
    final device = GetStdHandle(STD_INPUT_HANDLE).value;
    final waiting = calloc<Uint32>();
    try {
      if (!GetNumberOfConsoleInputEvents(device, waiting).value) {
        return const <TuiPress>[];
      }
      final count = waiting.value;
      if (count == 0) return const <TuiPress>[];

      final records = calloc<INPUT_RECORD>(count);
      final read = calloc<Uint32>();
      try {
        if (!ReadConsoleInput(device, records, count, read).value) {
          return const <TuiPress>[];
        }
        final presses = <TuiPress>[];
        for (var index = 0; index < read.value; index += 1) {
          final record = records[index];
          if (record.EventType != _keyEvent) continue;
          final event = record.Event.KeyEvent;
          if (!event.bKeyDown) continue;
          final press = _pressOf(event);
          if (press != null) presses.add(press);
        }
        return presses;
      } finally {
        free(read);
        free(records);
      }
    } finally {
      free(waiting);
    }
  }

  static TuiPress? _pressOf(KEY_EVENT_RECORD event) {
    final code = event.wVirtualKeyCode;
    final character = event.uChar.UnicodeChar;
    final control = event.dwControlKeyState & _controlPressed != 0;
    if (control && (code == VirtualKey.c || code == VirtualKey.d)) {
      return (key: TuiKey.quit, code: code, character: '');
    }
    final key = switch (code) {
      VirtualKey.up => TuiKey.up,
      VirtualKey.down => TuiKey.down,
      VirtualKey.left => TuiKey.left,
      VirtualKey.right => TuiKey.right,
      VirtualKey.enter => TuiKey.enter,
      VirtualKey.escape => TuiKey.escape,
      VirtualKey.backspace => TuiKey.backspace,
      VirtualKey.tab => TuiKey.tab,
      VirtualKey.space => TuiKey.space,
      VirtualKey.delete => TuiKey.delete,
      _ => TuiKey.character,
    };
    if (key == TuiKey.character && character == 0) return null;
    return (
      key: key,
      code: code,
      character: character == 0 ? '' : String.fromCharCode(character),
    );
  }

  static int? _consoleMode(STD_HANDLE handle) {
    if (!Platform.isWindows) return null;
    final mode = calloc<Uint32>();
    try {
      final device = GetStdHandle(handle).value;
      return GetConsoleMode(device, mode).value ? mode.value : null;
    } finally {
      free(mode);
    }
  }

  static void _setConsoleMode(STD_HANDLE handle, int mode) {
    if (!Platform.isWindows) return;
    SetConsoleMode(GetStdHandle(handle).value, CONSOLE_MODE(mode));
  }
}

/// Commands bind to physical keys, not letters: on a Russian layout the key
/// marked `D` types `в`. A letter's code is its ASCII capital.
abstract final class VirtualKey {
  static const int backspace = 0x08;
  static const int tab = 0x09;
  static const int enter = 0x0D;
  static const int escape = 0x1B;
  static const int space = 0x20;
  static const int left = 0x25;
  static const int up = 0x26;
  static const int right = 0x27;
  static const int down = 0x28;
  static const int delete = 0x2E;

  static const int a = 0x41;
  static const int c = 0x43;
  static const int d = 0x44;
  static const int l = 0x4C;
  static const int p = 0x50;
  static const int q = 0x51;
  static const int r = 0x52;
  static const int s = 0x53;
  static const int t = 0x54;

  static int of(String letter) => letter.toUpperCase().codeUnitAt(0);
}

enum TuiKey {
  up,
  down,
  left,
  right,
  enter,
  escape,
  backspace,
  tab,
  space,
  delete,
  character,
  quit,
}

/// Commands read `code`, the physical key. Text fields read `character`, what
/// the layout typed.
typedef TuiPress = ({TuiKey key, int code, String character});

extension TuiKeyPress on TuiKey {
  TuiPress get press => (key: this, code: 0, character: '');
}

extension TuiPressKey on TuiPress {
  bool isKey(String letter) => code == VirtualKey.of(letter);
}

/// A sequence split across chunks is kept for the next chunk, not guessed at.
final class _KeyDecoder extends Converter<List<int>, TuiPress> {
  const _KeyDecoder();

  @override
  TuiPress convert(List<int> input) =>
      decodeKeys(input).firstOrNull ?? TuiKey.character.press;

  @override
  Sink<List<int>> startChunkedConversion(Sink<TuiPress> sink) => _KeySink(sink);
}

final class _KeySink implements Sink<List<int>> {
  _KeySink(this._sink);

  final Sink<TuiPress> _sink;
  final List<int> _pending = <int>[];

  @override
  void add(List<int> data) {
    _pending.addAll(data);
    while (_pending.isNotEmpty) {
      final taken = _take(_pending);
      if (taken == null) return;
      _sink.add(taken.press);
      _pending.removeRange(0, taken.length);
    }
  }

  @override
  void close() => _sink.close();
}

Iterable<TuiPress> decodeKeys(List<int> bytes) sync* {
  final pending = <int>[...bytes];
  while (pending.isNotEmpty) {
    final taken = _take(pending);
    if (taken == null) return;
    yield taken.press;
    pending.removeRange(0, taken.length);
  }
}

/// Null when [bytes] hold only the start of a sequence.
({TuiPress press, int length})? _take(List<int> bytes) {
  final first = bytes.first;
  if (first == 0x1b) {
    if (bytes.length == 1) return (press: TuiKey.escape.press, length: 1);
    if (bytes[1] != 0x5b && bytes[1] != 0x4f) {
      return (press: TuiKey.escape.press, length: 1);
    }
    if (bytes.length < 3) return null;
    return switch (bytes[2]) {
      0x41 => (press: TuiKey.up.press, length: 3),
      0x42 => (press: TuiKey.down.press, length: 3),
      0x43 => (press: TuiKey.right.press, length: 3),
      0x44 => (press: TuiKey.left.press, length: 3),
      0x33 when bytes.length >= 4 => (press: TuiKey.delete.press, length: 4),
      0x33 => null,
      _ => (press: TuiKey.character.press, length: 3),
    };
  }
  return switch (first) {
    0x03 || 0x04 => (press: TuiKey.quit.press, length: 1),
    0x0d || 0x0a => (press: TuiKey.enter.press, length: 1),
    0x09 => (press: TuiKey.tab.press, length: 1),
    0x7f || 0x08 => (press: TuiKey.backspace.press, length: 1),
    0x20 => (
      press: (key: TuiKey.space, code: VirtualKey.space, character: ' '),
      length: 1,
    ),
    _ => _character(bytes),
  };
}

({TuiPress press, int length})? _character(List<int> bytes) {
  final first = bytes.first;
  final length = switch (first) {
    < 0x80 => 1,
    < 0xE0 => 2,
    < 0xF0 => 3,
    _ => 4,
  };
  if (bytes.length < length) return null;
  final text = utf8.decode(bytes.sublist(0, length), allowMalformed: true);
  return (
    press: (
      key: TuiKey.character,
      // A byte terminal sends no key codes, so the typed letter stands in.
      code: text.isEmpty ? 0 : VirtualKey.of(text),
      character: text,
    ),
    length: length,
  );
}
