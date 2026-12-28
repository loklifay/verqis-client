import 'dart:async';
import 'dart:io';

import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('dns');

typedef NameProbe = Future<bool> Function();

/// Reserved by IANA and interesting to no filter.
const String nameProbeHost = 'example.com';

const Duration _probeTimeout = Duration(seconds: 5);

/// Asks the system resolver the way any program does, so what fails for the
/// browser fails here. If a split rule routes this app past the tunnel, the
/// answer is about the physical network.
Future<bool> namesResolve() async {
  try {
    final addresses = await InternetAddress.lookup(nameProbeHost)
        .timeout(_probeTimeout);
    return addresses.isNotEmpty;
  } on TimeoutException {
    _logger.warning('The resolver did not answer under the tunnel');
    return false;
  } on SocketException catch (error, stackTrace) {
    _logger.warning('Names do not resolve under the tunnel', error, stackTrace);
    return false;
  }
}
