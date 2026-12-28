import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop/service_setting_sync.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/desktop/service_protocol.dart';
import '../../l10n/app_localizations.dart';
import '../traffic/traffic_providers.dart';
import 'lan_import_providers.dart';

/// The page the phone opens must stay reachable while the machine is invisible
/// on the local network. Stated in full, the empty list included.
final class LanPortsSetting extends ServiceSetting<List<int>> {
  const LanPortsSetting();

  @override
  AppLogger get logger => const AppLogger('lan-import');

  @override
  bool enabled(WidgetRef ref) => ref.watch(onDesktopHostProvider);

  @override
  void watch(WidgetRef ref, void Function({required bool byHand}) changed) {
    ref.listen<Set<int>>(
      lanOpenPortsProvider,
      (previous, next) => changed(byHand: true),
    );
  }

  @override
  List<int> read(WidgetRef ref) => [...ref.read(lanOpenPortsProvider)]..sort();

  @override
  bool same(List<int> left, List<int> right) => listEquals(left, right);

  /// The service starts with none open.
  @override
  bool worthSaying(WidgetRef ref, List<int> value) => value.isNotEmpty;

  @override
  (String, Map<String, Object?>) request(List<int> value) =>
      (ServiceProtocol.methodLocalPorts, <String, Object?>{'ports': value});

  @override
  String failureMessage(AppLocalizations l10n, AppFailure failure) =>
      l10n.lanImportPortNotDelivered;
}
