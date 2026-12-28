import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Tells a screen when it can be seen: a tab keeps it mounted behind another,
/// and a window closed into the tray keeps its tab in front.
mixin InSight<T extends StatefulWidget> on State<T> {
  AppLifecycleListener? _lifecycle;
  ValueListenable<TickerModeData>? _tickerMode;
  bool _appShown = switch (SchedulerBinding.instance.lifecycleState) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => false,
    _ => true,
  };
  bool? _inSight;

  /// Called first before the first build, then on every change.
  void onInSight({required bool inSight});

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onShow: () => _onAppShown(shown: true),
      onHide: () => _onAppShown(shown: false),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerMode = TickerMode.getValuesNotifier(context);
    if (tickerMode == _tickerMode) return;
    _tickerMode?.removeListener(_look);
    _tickerMode = tickerMode..addListener(_look);
    _look();
  }

  @override
  void dispose() {
    _tickerMode?.removeListener(_look);
    _lifecycle?.dispose();
    super.dispose();
  }

  void _onAppShown({required bool shown}) {
    _appShown = shown;
    _look();
  }

  void _look() {
    final inSight = _appShown && (_tickerMode?.value.enabled ?? true);
    if (inSight == _inSight) return;
    _inSight = inSight;
    onInSight(inSight: inSight);
  }
}
