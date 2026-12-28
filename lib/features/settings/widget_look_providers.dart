import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/platform/system_channel.dart';

part 'widget_look_providers.g.dart';

const AppLogger _logger = AppLogger('widget-look');

/// How see-through a newly placed widget's card is, in percent. Null where
/// there is no widget. Read anew on every visit, as each widget's configure
/// screen edits its own copy.
@riverpod
class WidgetTransparencyController extends _$WidgetTransparencyController {
  static const int step = 10;
  static const int maximum = 100;
  static const int standard = 0;

  @override
  Future<int?> build() async {
    try {
      return await ref.watch(systemChannelProvider).widgetTransparency();
    } on PlatformFailure catch (error, stackTrace) {
      _logger.warning(
        'The widget transparency could not be read',
        error,
        stackTrace,
      );
      return null;
    }
  }

  Future<void> select(int percent) async {
    if (state.value == null || state.value == percent) return;
    state = AsyncData(percent);
    await _write(ref.read(systemChannelProvider), percent);
  }
}

/// Asked again whenever the app comes back: the widget is placed on the home
/// screen, never in the app.
@Riverpod(keepAlive: true)
Future<bool> widgetPlaced(Ref ref) async {
  final lifecycle = AppLifecycleListener(onShow: ref.invalidateSelf);
  ref.onDispose(lifecycle.dispose);
  try {
    return await ref.watch(systemChannelProvider).widgetPlaced();
  } on PlatformFailure catch (error, stackTrace) {
    _logger.warning('No answer whether a widget is placed', error, stackTrace);
    return false;
  }
}

/// For a reset: the platform's copy is not among the preferences it clears.
Future<void> resetWidgetTransparency(SystemChannel channel) =>
    _write(channel, WidgetTransparencyController.standard);

Future<void> _write(SystemChannel channel, int percent) async {
  try {
    if (await channel.setWidgetTransparency(percent) == false) {
      _logger.warning('The widget transparency was not written');
    }
  } on PlatformFailure catch (error, stackTrace) {
    _logger.warning(
      'The platform did not take the widget transparency',
      error,
      stackTrace,
    );
  }
}
