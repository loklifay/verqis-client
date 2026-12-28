import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/tui/terminal.dart';

final class FakeConsole implements TuiConsole {
  FakeConsole({this.columns = 100, this.rows = 30});

  @override
  final int columns;

  @override
  final int rows;

  final StreamController<TuiPress> _keys = StreamController<TuiPress>();

  final List<List<String>> frames = <List<String>>[];

  bool closed = false;

  @override
  Stream<TuiPress> get keys => _keys.stream;

  @override
  void draw(List<String> lines) => frames.add(lines);

  @override
  void close() => closed = true;

  List<String> get screen => frames.isEmpty
      ? const <String>[]
      : <String>[for (final line in frames.last) plain(line)];

  String get text => screen.join('\n');

  Future<void> settle() => pumpEventQueue(times: 100);

  Future<void> press(TuiPress press) async {
    _keys.add(press);
    await settle();
  }

  Future<void> key(TuiKey key) => press(key.press);

  Future<void> letter(String letter) => press((
    key: TuiKey.character,
    code: VirtualKey.of(letter),
    character: letter,
  ));

  Future<void> type(String text) async {
    for (final rune in text.runes) {
      final character = String.fromCharCode(rune);
      await press((
        key: character == ' ' ? TuiKey.space : TuiKey.character,
        code: 0,
        character: character,
      ));
    }
  }

  /// Not awaited: a controller nobody listened to never delivers done.
  void dispose() => unawaited(_keys.close());
}

String plain(String line) =>
    line.replaceAll(RegExp('\x1b\\[[0-9;?]*[A-Za-z]'), '');
