import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';

/// No retry for remote failures: repeated logins with a wrong password get
/// banned by fail2ban.
Duration? appProviderRetry(int retryCount, Object error) => switch (error) {
  SshFailure() || ServerFailure() || PatchFailure() || WebDavFailure() => null,
  _ => ProviderContainer.defaultRetry(retryCount, error),
};
