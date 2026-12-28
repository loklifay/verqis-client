import 'package:flutter/services.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/logging/app_logger.dart';

part 'link_opener.g.dart';

const AppLogger _logger = AppLogger('links');

/// False when nothing on the device would open it.
typedef LinkOpener = Future<bool> Function(Uri url);

/// A seam, so a widget test opens no browser.
@Riverpod(keepAlive: true)
LinkOpener linkOpener(Ref ref) => _openOutside;

Future<bool> _openOutside(Uri url) async {
  try {
    return await launchUrl(url, mode: LaunchMode.externalApplication);
  } on PlatformException catch (error) {
    _logger.warning('No application opened a link', error);
    return false;
  }
}
