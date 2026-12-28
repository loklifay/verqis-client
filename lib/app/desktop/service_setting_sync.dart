import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/desktop/service_client.dart';
import '../../data/desktop/service_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import '../theme/theme_providers.dart';

/// A setting that must act with no tunnel running, so it cannot ride along
/// with the config and is pushed by [ServiceSettingSync].
abstract class ServiceSetting<T> {
  const ServiceSetting();

  AppLogger get logger;

  bool enabled(WidgetRef ref);

  /// The preference that keeps a change by hand owed past this window, for a
  /// setting whose [worthSaying] would otherwise let a new window drop it.
  String? get owedKey => null;

  /// A change made by hand is re-stated after a service outage or a new call
  /// connection, and only its failed push is announced.
  void watch(WidgetRef ref, void Function({required bool byHand}) changed);

  /// Null while unknown: a list still loading is not an empty list.
  T? read(WidgetRef ref);

  bool same(T left, T right);

  /// Whether to state [value] before anything was stated: the service starts
  /// from its own saved copy.
  bool worthSaying(WidgetRef ref, T value);

  (String method, Map<String, Object?> params) request(T value);

  String failureMessage(AppLocalizations l10n, AppFailure failure);
}

/// Pushes on every change and again whenever the service comes back or is
/// reached on a new call connection: the service may tie a setting to the
/// connection that stated it.
class ServiceSettingSync<T> extends ConsumerStatefulWidget {
  const ServiceSettingSync({
    required this.setting,
    required this.child,
    super.key,
  });

  final ServiceSetting<T> setting;
  final Widget child;

  @override
  ConsumerState<ServiceSettingSync<T>> createState() =>
      _ServiceSettingSyncState<T>();
}

class _ServiceSettingSyncState<T> extends ConsumerState<ServiceSettingSync<T>> {
  /// Null when nothing was told, including after the service went away.
  T? _sent;

  /// A change by hand the service has not yet taken.
  late bool _undelivered = switch (widget.setting.owedKey) {
    final key? => ref.read(sharedPreferencesProvider).getBool(key) ?? false,
    null => false,
  };

  /// Moves with every change by hand, so an answer to a value sent before one
  /// does not count that one as taken.
  int _revision = 0;

  /// One request at a time, so answers out of order cannot record the wrong
  /// value. What changes meanwhile is pushed once the request is back.
  bool _pushing = false;
  bool _pushAgain = false;
  bool _announceAgain = false;

  /// Moves when the service goes away or the call connection is replaced, so
  /// an answer on the one before is not taken for what the new one holds.
  int _instance = 0;

  @override
  Widget build(BuildContext context) {
    if (!widget.setting.enabled(ref)) return widget.child;

    widget.setting.watch(ref, ({required bool byHand}) {
      if (byHand) {
        _owe(owed: true);
        _revision++;
      }
      unawaited(_push(announce: byHand));
    });
    ref.listen<AsyncValue<ServiceStatus>>(desktopServiceStatusProvider, (
      previous,
      next,
    ) {
      if (next.value != ServiceStatus.ready) {
        _sent = null;
        _instance++;
        return;
      }
      unawaited(_push());
    });
    ref.listen<AsyncValue<int>>(serviceCallConnectionProvider, (
      previous,
      next,
    ) {
      final before = previous?.value;
      if (before == null || before == next.value) return;
      _sent = null;
      _instance++;
      unawaited(_push());
    });

    return widget.child;
  }

  void _owe({required bool owed}) {
    if (_undelivered == owed) return;
    _undelivered = owed;
    final key = widget.setting.owedKey;
    if (key == null) return;
    final preferences = ref.read(sharedPreferencesProvider);
    unawaited(
      (owed ? preferences.setBool(key, true) : preferences.remove(key))
          .catchError(
            (Object error) =>
                widget.setting.logger.warning('$key was not kept: $error'),
          ),
    );
  }

  Future<void> _push({bool announce = false}) async {
    if (_pushing) {
      _pushAgain = true;
      _announceAgain |= announce;
      return;
    }
    _pushing = true;
    try {
      var announcing = announce;
      do {
        _pushAgain = false;
        await _pushOnce(announce: announcing);
        announcing = _announceAgain;
        _announceAgain = false;
      } while (_pushAgain && mounted);
    } finally {
      _pushing = false;
    }
  }

  Future<void> _pushOnce({required bool announce}) async {
    final setting = widget.setting;
    if (ref.read(desktopServiceStatusProvider).value != ServiceStatus.ready) {
      return;
    }

    final value = setting.read(ref);
    if (value == null) return;

    final sent = _sent;
    if (sent != null && setting.same(sent, value)) {
      _owe(owed: false);
      return;
    }
    if (sent == null && !_undelivered && !setting.worthSaying(ref, value)) {
      return;
    }

    final (method, params) = setting.request(value);
    final instance = _instance;
    final revision = _revision;
    try {
      await ref.read(serviceClientProvider).call(method, params);
      if (instance != _instance) return;
      _sent = value;
      if (revision == _revision) _owe(owed: false);
    } on AppFailure catch (failure) {
      _sent = null;
      setting.logger.failure('The service did not take $method', failure);
      if (announce && mounted) {
        ref
            .read(toastQueueProvider.notifier)
            .error(
              setting.failureMessage(AppLocalizations.of(context), failure),
            );
      }
    }
  }
}
