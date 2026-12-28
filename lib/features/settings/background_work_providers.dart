import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/platform/platform_providers.dart';

part 'background_work_providers.g.dart';

/// Only Android stops an app to save the battery behind a running tunnel.
@riverpod
bool backgroundWorkSupported(Ref ref) => Platform.isAndroid;

/// Asked again on every resume: the answer is given on a system screen that
/// nothing here hears from.
@riverpod
Future<bool> backgroundWorkAllowed(Ref ref) async {
  final lifecycle = AppLifecycleListener(onShow: ref.invalidateSelf);
  ref.onDispose(lifecycle.dispose);
  return ref.watch(systemChannelProvider).batteryExempt();
}
