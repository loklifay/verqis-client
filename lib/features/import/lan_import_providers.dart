import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/config_import.dart';
import '../../data/platform/system_channel.dart';
import '../../data/share/lan_key_receiver.dart';
import '../networks/trusted_networks_providers.dart';
import 'lan_page.dart';

part 'lan_import_providers.g.dart';

const AppLogger _logger = AppLogger('lan-import');

const Duration lanImportLifetime = Duration(minutes: 10);

bool canReceiveOverLan(DeviceTraits device) =>
    device.isTelevision || Platform.isWindows || Platform.isLinux;

@Riverpod(keepAlive: true)
LanKeyInboxOpener lanKeyInboxOpener(Ref ref) => LanKeyReceiver.open;

@Riverpod(keepAlive: true)
Future<String> lanPageTemplate(Ref ref) => rootBundle.loadString(lanPageAsset);

@Riverpod(keepAlive: true)
Future<List<InternetAddress>> Function() lanAddressFinder(Ref ref) =>
    () async =>
        lanAddresses(underneath: (await freshNetworkFingerprint(ref))?.subnet);

/// The ports a page for the phone listens on, which the desktop service keeps
/// reachable from the local network. Outlives the screen that opens them.
@Riverpod(keepAlive: true)
class LanOpenPorts extends _$LanOpenPorts {
  @override
  Set<int> build() => const {};

  void open(int port) => state = {...state, port};

  void close(int port) => state = {...state}..remove(port);
}

sealed class LanImportState {
  const LanImportState();
}

final class LanImportOpening extends LanImportState {
  const LanImportOpening();
}

final class LanImportOpen extends LanImportState {
  const LanImportOpen({
    required this.link,
    required this.until,
    required this.hasOtherAddress,
  });

  final Uri link;
  final DateTime until;

  final bool hasOtherAddress;
}

final class LanImportNoNetwork extends LanImportState {
  const LanImportNoNetwork();
}

final class LanImportFailed extends LanImportState {
  const LanImportFailed();
}

final class LanImportClosed extends LanImportState {
  const LanImportClosed();
}

final class LanImportReceived extends LanImportState {
  const LanImportReceived(this.config);

  final ImportedConfig config;
}

/// The listener lives exactly as long as the screen showing its code.
@riverpod
class LanImportController extends _$LanImportController {
  LanKeyInbox? _inbox;
  Timer? _expiry;
  List<InternetAddress> _addresses = const [];
  int _address = 0;
  LanPage? _page;

  /// Read in [build]: the listener is closed on dispose, where ref is gone.
  LanOpenPorts? _ports;

  /// A listener an older call opened after a newer one started is closed.
  int _generation = 0;

  @override
  LanImportState build() {
    _ports = ref.read(lanOpenPortsProvider.notifier);
    ref.onDispose(() => unawaited(_close()));
    return const LanImportOpening();
  }

  Future<void> open(LanPageContent content) async {
    final generation = ++_generation;
    state = const LanImportOpening();
    final template = await ref.read(lanPageTemplateProvider.future);
    if (!ref.mounted || generation != _generation) return;
    final page = lanPageOf(template, content);
    _page = page;
    await _close();
    final addresses = await ref.read(lanAddressFinderProvider)();
    if (!ref.mounted || generation != _generation) return;
    _addresses = addresses;
    if (addresses.isEmpty) {
      state = const LanImportNoNetwork();
      return;
    }
    _address = 0;
    await _listen(page, generation);
  }

  Future<void> nextAddress() async {
    final page = _page;
    if (page == null || _addresses.length < 2) return;
    final generation = ++_generation;
    _address = (_address + 1) % _addresses.length;
    await _close();
    await _listen(page, generation);
  }

  Future<void> _listen(LanPage page, int generation) async {
    try {
      final inbox = await ref.read(lanKeyInboxOpenerProvider)(
        address: _addresses[_address],
        page: page,
        onKey: _offer,
      );
      if (!ref.mounted || generation != _generation) {
        await inbox.close();
        return;
      }
      _inbox = inbox;
      _ports?.open(inbox.link.port);
      _expiry = Timer(lanImportLifetime, _expire);
      state = LanImportOpen(
        link: inbox.link,
        until: DateTime.now().add(lanImportLifetime),
        hasOtherAddress: _addresses.length > 1,
      );
    } on SocketException catch (error, stackTrace) {
      _logger.warning('Receiving could not be opened', error, stackTrace);
      if (ref.mounted && generation == _generation) {
        state = const LanImportFailed();
      }
    }
  }

  /// The receiver closes itself after answering, closing it here would cut the
  /// answer off.
  Future<bool> _offer(String text) async {
    if (!ref.mounted || state is! LanImportOpen) return false;
    switch (importConfigFromText(text)) {
      case Success(:final value):
        _expiry?.cancel();
        _forget(_inbox);
        _inbox = null;
        state = LanImportReceived(value);
        return true;
      case Failure():
        return false;
    }
  }

  void _expire() {
    unawaited(_close());
    if (ref.mounted) state = const LanImportClosed();
  }

  Future<void> _close() async {
    _expiry?.cancel();
    _expiry = null;
    final inbox = _inbox;
    _inbox = null;
    if (inbox == null) return;
    await inbox.close();
    // After the await: on dispose no other provider may change synchronously.
    _forget(inbox);
  }

  void _forget(LanKeyInbox? inbox) {
    if (inbox == null) return;
    _ports?.close(inbox.link.port);
  }
}
