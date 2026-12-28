import 'dart:async';

import '../../data/desktop/service_protocol.dart';
import '../commands.dart';
import '../l10n/cli_strings.g.dart';
import '../workspace.dart';
import 'screen.dart';
import 'terminal.dart';

/// Everything a screen needs of the outside world, so no screen reaches for a
/// global.
final class TuiApp {
  TuiApp({
    required this.terminal,
    required this.workspace,
    required this.commands,
    required this.strings,
  });

  final TuiConsole terminal;
  final CliWorkspace workspace;
  final CliCommands commands;
  final CliStrings strings;

  final List<TuiScreen> _stack = <TuiScreen>[];

  String? status;

  _Prompt? _prompt;

  bool _running = true;

  final List<TuiPress> _waiting = <TuiPress>[];
  bool _answering = false;

  TuiScreen get current => _stack.last;

  Future<void> run(TuiScreen first) async {
    _stack.add(first);
    await first.load();
    redraw();

    final finished = Completer<void>();
    final ticks = Timer.periodic(const Duration(seconds: 1), (_) {
      if (current.ticks) redraw();
    });
    final notifications = workspace.service.notifications.listen((
      notification,
    ) {
      if (notification.method == ServiceProtocol.notifyReload) {
        unawaited(reload());
        return;
      }
      current.onNotification(notification.method, notification.params);
      if (current.ticks) redraw();
    });
    final presses = terminal.keys.listen(
      (press) => _receive(press, finished),
      onDone: () {
        _running = false;
        if (!_answering && !finished.isCompleted) finished.complete();
      },
    );

    try {
      await finished.future;
    } finally {
      ticks.cancel();
      await presses.cancel();
      await notifications.cancel();
    }
  }

  /// A prompt gets keys at once: screens ask from inside a key's handler, so
  /// queueing them behind it would deadlock.
  void _receive(TuiPress press, Completer<void> finished) {
    final prompt = _prompt;
    if (prompt != null) {
      prompt.press(press);
      redraw();
      return;
    }
    _waiting.add(press);
    if (!_answering) unawaited(_answerWaiting(finished));
  }

  Future<void> _answerWaiting(Completer<void> finished) async {
    _answering = true;
    try {
      while (_running && _waiting.isNotEmpty) {
        await _handle(_waiting.removeAt(0));
      }
    } on Object catch (error, stackTrace) {
      // Out through [run], whose caller restores the console.
      if (!finished.isCompleted) finished.completeError(error, stackTrace);
    } finally {
      _answering = false;
    }
    if (!_running && !finished.isCompleted) finished.complete();
  }

  Future<void> reload() async {
    await current.load();
    redraw();
  }

  void redraw() {
    terminal.draw(
      renderScreen(
        current,
        columns: terminal.columns,
        rows: terminal.rows,
        status: _prompt?.line ?? status,
      ),
    );
  }

  /// Shown until the next key.
  void say(String message) {
    status = message;
    redraw();
  }

  /// Null on Escape.
  Future<String?> ask(String label, {String initial = ''}) {
    final prompt = _Prompt(label, initial);
    _prompt = prompt;
    redraw();
    return prompt.answer.future.whenComplete(() {
      _prompt = null;
      redraw();
    });
  }

  Future<bool> confirm(String question) async {
    final answer = await ask('$question [y/n]');
    return answer != null && answer.toLowerCase().startsWith('y');
  }

  Future<void> _handle(TuiPress press) async {
    final prompt = _prompt;
    if (prompt != null) {
      prompt.press(press);
      redraw();
      return;
    }

    status = null;
    switch (press.key) {
      case TuiKey.quit:
        _running = false;
        return;
      case TuiKey.up:
        current.move(-1);
        redraw();
        return;
      case TuiKey.down:
        current.move(1);
        redraw();
        return;
      case TuiKey.escape || TuiKey.left:
        await _leave();
        return;
      default:
        break;
    }

    if (press.key == TuiKey.right) {
      await _apply(await current.forward());
      return;
    }

    await _apply(await current.press(press));
  }

  Future<void> _apply(TuiOutcome outcome) async {
    switch (outcome) {
      case TuiPush(:final screen):
        _stack.add(screen);
        await screen.load();
      case TuiPop():
        await _leave();
      case TuiQuit():
        _running = false;
        return;
      case TuiStay():
        break;
    }
    redraw();
  }

  Future<void> _leave() async {
    if (_stack.length == 1) {
      _running = false;
      return;
    }
    _stack.removeLast();
    await current.load();
    redraw();
  }
}

final class _Prompt {
  _Prompt(this.label, String initial) : _typed = StringBuffer(initial);

  final String label;
  final StringBuffer _typed;
  final Completer<String?> answer = Completer<String?>();

  String get line => '$label: $_typed▏';

  void press(TuiPress press) {
    switch (press.key) {
      case TuiKey.enter:
        answer.complete(_typed.toString().trim());
      case TuiKey.escape || TuiKey.quit:
        answer.complete(null);
      case TuiKey.backspace:
        final text = _typed.toString();
        _typed
          ..clear()
          ..write(text.isEmpty ? '' : text.substring(0, text.length - 1));
      case TuiKey.space:
        _typed.write(' ');
      case TuiKey.character:
        _typed.write(press.character);
      default:
        break;
    }
  }
}
