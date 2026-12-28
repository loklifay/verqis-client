import 'dart:async';
import 'dart:io';

import 'package:verqis_client/data/platform/import_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const EventChannel _events = EventChannel('io.verqis.client/import');

const String _link = 'vpn://AAAAJHicK0ktLlGyUgpILEktUrIC';

Map<String, Object?> _textEvent(
  String text, {
  String? source,
  bool trusted = false,
}) => {'text': text, 'source': source, 'trusted': trusted};

String _text(ImportArrival arrival) => switch (arrival) {
  ImportedText(:final text) => text,
  ImportedFile() => fail('a link arrived as a file'),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late AndroidImportChannel channel;

  setUp(() => channel = AndroidImportChannel());

  tearDown(
    () => messenger.setMockMethodCallHandler(MethodChannel(_events.name), null),
  );

  Future<void> emit(Object? event) => messenger.handlePlatformMessage(
    _events.name,
    const StandardMethodCodec().encodeSuccessEnvelope(event),
    (_) {},
  );

  Future<void> emitError(String code) => messenger.handlePlatformMessage(
    _events.name,
    const StandardMethodCodec().encodeErrorEnvelope(code: code, message: code),
    (_) {},
  );

  test('a config from the system reaches the stream', () async {
    final configs = <String>[];
    final subscription = channel.arrivals.map(_text).listen(configs.add);
    addTearDown(subscription.cancel);

    await emit(_textEvent(_link));

    expect(configs.single, _link);
  });

  test('the same config twice is delivered twice', () async {
    final configs = <String>[];
    final subscription = channel.arrivals.map(_text).listen(configs.add);
    addTearDown(subscription.cancel);

    await emit(_textEvent(_link));
    await emit(_textEvent(_link));

    expect(configs, <String>[_link, _link]);
  });

  test('an empty or non-string event is dropped', () async {
    final configs = <String>[];
    final subscription = channel.arrivals.map(_text).listen(configs.add);
    addTearDown(subscription.cancel);

    await emit(_textEvent(''));
    await emit(42);
    await emit(_textEvent(_link));

    expect(configs.single, _link);
  });

  test('a link carries who opened it and whether a shortcut did', () async {
    final arrivals = <ImportArrival>[];
    final subscription = channel.arrivals.listen(arrivals.add);
    addTearDown(subscription.cancel);

    await emit(_textEvent(_link, source: 'Chrome (com.android.chrome)'));
    await emit(_textEvent('verqis://server/a', trusted: true));

    expect(arrivals, [
      isA<ImportedText>()
          .having(
            (text) => text.source,
            'source',
            'Chrome (com.android.chrome)',
          )
          .having((text) => text.trusted, 'trusted', isFalse),
      isA<ImportedText>()
          .having((text) => text.source, 'source', isNull)
          .having((text) => text.trusted, 'trusted', isTrue),
    ]);
  });

  test('a file arrives as its bytes', () async {
    final files = <Uint8List>[];
    final subscription = channel.arrivals.listen(
      (arrival) =>
          files.addAll([if (arrival case ImportedFile(:final bytes)) bytes]),
    );
    addTearDown(subscription.cancel);

    await emit(Uint8List.fromList([0x56, 0x45, 0x52, 0, 0xFF]));

    expect(files.single, [0x56, 0x45, 0x52, 0, 0xFF]);
  });

  test('a stream error does not close the stream', () async {
    final configs = <String>[];
    final failures = <Object>[];
    final subscription = channel.arrivals
        .map(_text)
        .listen(configs.add, onError: failures.add);
    addTearDown(subscription.cancel);

    await emitError('import_failed');
    await emit(_textEvent(_link));

    expect(failures, isEmpty);
    expect(configs.single, _link);
  });

  group('the desktop channel', () {
    late StreamController<String> launches;

    setUp(() => launches = StreamController<String>.broadcast());
    tearDown(() => launches.close());

    DesktopImportChannel channelWith({String? launchLink}) =>
        DesktopImportChannel(launches: launches.stream, launchLink: launchLink);

    test('the link the copy was started with arrives first', () async {
      final desktop = channelWith(launchLink: _link);
      final configs = <String>[];
      final subscription = desktop.arrivals.map(_text).listen(configs.add);
      addTearDown(subscription.cancel);

      await Future<void>.delayed(Duration.zero);

      expect(configs.single, _link);
    });

    test('a second listener does not import the same start again', () async {
      final desktop = channelWith(launchLink: _link);
      final first = <String>[];
      final firstSubscription = desktop.arrivals.map(_text).listen(first.add);
      addTearDown(firstSubscription.cancel);
      await Future<void>.delayed(Duration.zero);

      final second = <String>[];
      final secondSubscription = desktop.arrivals.map(_text).listen(second.add);
      addTearDown(secondSubscription.cancel);
      await Future<void>.delayed(Duration.zero);

      expect(first.single, _link);
      expect(second, isEmpty);
    });

    test('a link handed over by a later copy arrives too', () async {
      final desktop = channelWith();
      final configs = <String>[];
      final subscription = desktop.arrivals.map(_text).listen(configs.add);
      addTearDown(subscription.cancel);
      await Future<void>.delayed(Duration.zero);

      launches.add(_link);
      await Future<void>.delayed(Duration.zero);

      expect(configs.single, _link);
    });

    group('a file dragged onto the window', () {
      late Directory folder;
      late StreamController<List<String>> drops;

      setUp(() {
        folder = Directory.systemTemp.createTempSync('dropped');
        drops = StreamController<List<String>>.broadcast();
      });

      tearDown(() async {
        await drops.close();
        folder.deleteSync(recursive: true);
      });

      Future<List<ImportArrival>> drop(List<String> paths) async {
        final desktop = DesktopImportChannel(
          launches: launches.stream,
          drops: drops.stream,
        );
        final arrivals = <ImportArrival>[];
        final first = Completer<void>();
        final subscription = desktop.arrivals.listen((arrival) {
          arrivals.add(arrival);
          if (!first.isCompleted) first.complete();
        });
        addTearDown(subscription.cancel);
        await Future<void>.delayed(Duration.zero);
        drops.add(paths);
        // The pause after the first arrival lets one that should not come show.
        await first.future.timeout(
          const Duration(seconds: 10),
          onTimeout: () {},
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return arrivals;
      }

      test('arrives as its bytes', () async {
        final file = File('${folder.path}/wg0.conf')..writeAsStringSync(_link);

        final arrivals = await drop([file.path]);

        expect(arrivals.single, isA<ImportedFile>());
        expect(
          String.fromCharCodes((arrivals.single as ImportedFile).bytes),
          _link,
        );
      });

      test('a file that is gone is passed over, the next one read', () async {
        final file = File('${folder.path}/b.conf')..writeAsStringSync(_link);

        final arrivals = await drop(['${folder.path}/gone.conf', file.path]);

        expect(arrivals, hasLength(1));
      });
    });
  });

  group('the link on the command line', () {
    test('a scheme is told apart from a flag', () {
      expect(launchLinkOf(<String>['--tray', _link]), _link);
      expect(launchLinkOf(<String>['--tray']), isNull);
      expect(launchLinkOf(const <String>[]), isNull);
    });

    test('anything with a scheme is taken, and the import decides', () {
      expect(launchLinkOf(<String>['verqis://body']), 'verqis://body');
      expect(launchLinkOf(<String>[r'C:\keys\wg0.conf']), isNull);
    });
  });
}
