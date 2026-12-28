import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/server_circle_push.dart';

import '../../data/tunnel/fake_tunnel_channel.dart';

final class _Live extends Notifier<String?> {
  @override
  String? build() => null;

  void wants(String? listed) => state = listed;
}

final class _WrittenStop {
  int written = 0;

  Map<String, Object?> toJson() {
    written++;
    return <String, Object?>{'id': 'a'};
  }
}

final _live = NotifierProvider<_Live, String?>(_Live.new);

void main() {
  final first = jsonEncode([
    <String, Object?>{'id': 'a'},
  ]);
  final second = jsonEncode([
    <String, Object?>{'id': 'a'},
    <String, Object?>{'id': 'b'},
  ]);
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  setUp(() {
    channel = FakeTunnelChannel();
    container = ProviderContainer(
      overrides: [
        tunnelChannelProvider.overrideWithValue(channel),
        liveServerCircleProvider.overrideWith((ref) => ref.watch(_live)),
      ],
    );
    container.listen(serverCirclePushProvider, (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> wants(String? listed) async {
    container.read(_live.notifier).wants(listed);
    await pumpEventQueue();
  }

  void raise(Map<String, Object?> config) =>
      container.read(runningTunnelConfigProvider.notifier).started(config);

  Future<void> reportUp() async {
    channel.emitStatus(ConnectionStatus.connected);
    await pumpEventQueue();
  }

  test('a circle the session was raised with is not sent', () async {
    raise({ConfigKeys.serverCircle: jsonDecode(first)});
    await wants(first);
    expect(channel.serverCircleSent, isEmpty);

    await wants(second);
    expect(channel.serverCircleSent, [jsonDecode(second)]);
  });

  test('the circle the session was raised with is written out once, however '
      'often it reports up', () async {
    final stop = _WrittenStop();
    raise({
      ConfigKeys.serverCircle: [stop],
    });
    await wants(first);
    await reportUp();
    await reportUp();

    expect(stop.written, 1);
    expect(channel.serverCircleSent, isEmpty);
  });

  test('a circle taken is sent once, however often the session reports '
      'up', () async {
    await wants(first);
    await reportUp();
    await reportUp();

    expect(channel.serverCircleSent, [jsonDecode(first)]);
  });

  for (final (answer, taken) in [('took', true), ('refused', false)]) {
    test('a circle the session before $answer goes to the new one once, though '
        'it reported up before the answer', () async {
      final held = channel.serverCircleHeld = Completer<void>();
      channel.serverCircleTaken = taken;
      await wants(first);
      raise(const <String, Object?>{});
      await reportUp();
      channel
        ..serverCircleHeld = null
        ..serverCircleTaken = true;
      held.complete();
      await pumpEventQueue();
      expect(channel.serverCircleSent, [jsonDecode(first), jsonDecode(first)]);

      await reportUp();
      expect(channel.serverCircleSent, hasLength(2));
    });
  }

  test('a refusal is followed by the circle edited meanwhile, and not by '
      'the same one', () async {
    final held = channel.serverCircleHeld = Completer<void>();
    channel.serverCircleTaken = false;
    await wants(first);
    await wants(second);
    channel.serverCircleHeld = null;
    held.complete();
    await pumpEventQueue();

    expect(channel.serverCircleSent, [jsonDecode(first), jsonDecode(second)]);
  });
}
