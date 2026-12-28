import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/logging/app_logger.dart';
import 'package:verqis_client/data/desktop/desktop_window.dart';

const MethodChannel _channel = MethodChannel('io.verqis.client/window');

/// The half of `window_plugin.cpp` that hands a later start to the copy running.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late ChannelDesktopWindow window;

  setUp(() => window = ChannelDesktopWindow(holdsRendererLoss: true));

  tearDown(() {
    window.dispose();
    messenger.setMockMethodCallHandler(_channel, null);
  });

  Future<void> launched() => messenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(const MethodCall('launched')),
    (_) {},
  );

  /// The runner's queue: each take answers what was handed over since.
  List<List<Object?>> holding(List<List<Object?>> takes) {
    final taken = <List<Object?>>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method != 'takeLaunches') return null;
      final next = takes.isEmpty ? const <Object?>[] : takes.removeAt(0);
      taken.add(next);
      return next;
    });
    return taken;
  }

  test('a start handed over is announced', () async {
    var announced = 0;
    final subscription = window.launches.listen((_) => announced++);
    addTearDown(subscription.cancel);

    await launched();

    expect(announced, 1);
  });

  test('starts handed over before anyone listened are announced once, when '
      'somebody does, and import nothing', () async {
    holding([
      ['', ''],
    ]);
    await launched();
    final links = <String>[];
    final linked = window.launchedLinks.listen(links.add);
    addTearDown(linked.cancel);
    await launched();

    var announced = 0;
    final subscription = window.launches.listen((_) => announced++);
    addTearDown(subscription.cancel);
    await pumpEventQueue();
    final again = window.launches.listen((_) => announced++);
    addTearDown(again.cancel);
    await pumpEventQueue();

    expect(announced, 1);
    expect(links, isEmpty);
  });

  test('links handed over before the listen arrive in order, a repeat '
      'as its own, a plain start as none', () async {
    holding([
      ['vpn://AAAA', '', 'vpn://BBBB', 'vpn://AAAA'],
    ]);
    final links = <String>[];
    final subscription = window.launchedLinks.listen(links.add);
    addTearDown(subscription.cancel);

    await pumpEventQueue();

    expect(links, ['vpn://AAAA', 'vpn://BBBB', 'vpn://AAAA']);
  });

  test('a link handed over after the listen is taken when announced', () async {
    final taken = holding([
      <Object?>[],
      ['vpn://CCCC'],
    ]);
    final links = <String>[];
    final subscription = window.launchedLinks.listen(links.add);
    addTearDown(subscription.cancel);
    await pumpEventQueue();

    await launched();
    await pumpEventQueue();

    expect(taken, hasLength(2));
    expect(links, ['vpn://CCCC']);
  });

  test('a runner that holds no links answers none', () async {
    final links = <String>[];
    final subscription = window.launchedLinks.listen(links.add);
    addTearDown(subscription.cancel);

    await launched();
    await pumpEventQueue();

    expect(links, isEmpty);
  });

  test('files dropped on the window arrive as their paths', () async {
    final drops = <List<String>>[];
    final subscription = window.drops.listen(drops.add);
    addTearDown(subscription.cancel);

    await messenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('dropped', <Object?>[r'C:\keys\wg0.conf', '', 7]),
      ),
      (_) {},
    );

    expect(drops, [
      [r'C:\keys\wg0.conf'],
    ]);
  });

  /// The runner's flag: set by the loss, cleared by the take that reads it.
  void holdingRendererLoss(bool Function() lost, void Function() taken) {
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method != 'takeRendererLoss') return null;
      final answer = lost();
      taken();
      return answer;
    });
  }

  Future<void> rendererLost() => messenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(
      const MethodCall('event', 'rendererLost'),
    ),
    (_) {},
  );

  test('a lost graphics device arrives as its own event', () async {
    var lost = false;
    holdingRendererLoss(() => lost, () => lost = false);
    final events = <WindowEvent>[];
    final subscription = window.events.listen(events.add);
    addTearDown(subscription.cancel);
    await pumpEventQueue();

    lost = true;
    await rendererLost();
    await pumpEventQueue();

    expect(events, <WindowEvent>[WindowEvent.rendererLost]);
  });

  test('an installer about to replace the files arrives as its own '
      'event', () async {
    final events = <WindowEvent>[];
    final subscription = window.events.listen(events.add);
    addTearDown(subscription.cancel);

    await messenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('event', 'installerWaits'),
      ),
      (_) {},
    );
    await pumpEventQueue();

    expect(events, <WindowEvent>[WindowEvent.installerWaits]);
  });

  test('a graphics device lost before anyone listened arrives once, when '
      'somebody does', () async {
    var lost = true;
    holdingRendererLoss(() => lost, () => lost = false);
    await rendererLost();

    final events = <WindowEvent>[];
    final subscription = window.events.listen(events.add);
    addTearDown(subscription.cancel);
    await pumpEventQueue();
    final again = window.events.listen(events.add);
    addTearDown(again.cancel);
    await pumpEventQueue();

    expect(events, <WindowEvent>[WindowEvent.rendererLost]);
  });

  test('a maximized window says where it goes back to', () async {
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method != 'placement') return null;
      return <String, Object?>{
        'frame': <int>[-8, -8, 1928, 1048],
        'restore': <int>[300, 200, 1200, 800],
        'maximized': true,
        'minimized': false,
        'visible': true,
      };
    });

    final placement = await window.placement();

    expect(placement?.state, WindowState.maximized);
    expect(placement?.restoreFrame, const Rect.fromLTRB(300, 200, 1200, 800));
  });

  test('the link travels to the running copy, and its answer back', () async {
    final asked = <MethodCall>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      asked.add(call);
      return true;
    });

    expect(await window.forwardLaunch(link: 'vpn://AAAA'), isTrue);
    expect(await window.forwardLaunch(), isTrue);

    expect(asked.map((call) => call.method), everyElement('forwardLaunch'));
    expect(asked.map((call) => call.arguments), <Object?>[
      {'link': 'vpn://AAAA'},
      {'link': ''},
    ]);
  });

  test('a message box carries its title and text to the runner', () async {
    final asked = <MethodCall>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      asked.add(call);
      return true;
    });

    await window.alert(title: 'Verqis', message: 'The link did not arrive.');

    expect(asked.single.method, 'alert');
    expect(asked.single.arguments, {
      'title': 'Verqis',
      'message': 'The link did not arrive.',
    });
  });

  group('a show no reveal asked for', () {
    late bool wasEnabled;

    setUp(() {
      wasEnabled = AppLogger.enabled;
      AppLogger.clearRecent();
      AppLogger.enabled = true;
    });

    tearDown(() {
      AppLogger.clearRecent();
      AppLogger.enabled = wasEnabled;
    });

    const show = <String, Object?>{
      'afterMs': 13,
      'otherThread': true,
      'program': 'PowerToys.exe',
      'windowClass': 'HwndWrapper',
    };

    test('kept before Dart asked is logged once it does', () async {
      messenger.setMockMethodCallHandler(_channel, (call) async {
        return call.method == 'watchForeignShows' ? <Object?>[show] : null;
      });

      await window.watchForeignShows();

      expect(
        AppLogger.recent.single,
        contains(
          'shown without a reveal 13ms after start, from another thread, '
          'with PowerToys.exe (HwndWrapper) in front',
        ),
      );
    });

    test('later is logged as it comes', () async {
      await messenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('shownByOther', show),
        ),
        (_) {},
      );

      expect(AppLogger.recent.single, contains('PowerToys.exe'));
    });
  });

  // A runner without the method is an older build, not a running copy.
  test('no runner to ask is no copy that took it', () async {
    expect(await window.forwardLaunch(link: 'vpn://AAAA'), isFalse);
  });
}
