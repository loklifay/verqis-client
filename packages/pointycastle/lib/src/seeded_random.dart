// See file LICENSE for more information.

library src.seeded_random;

import 'package:pointycastle/api.dart';
import 'package:pointycastle/random/fortuna_random.dart';
import 'package:pointycastle/src/platform_check/platform_check.dart';

/// The default random of the algorithms that take none, built by type:
/// `SecureRandom()` asks the registry for an empty name, which nothing
/// registers, and keeps every registered algorithm linked.
SecureRandom seededRandom() => FortunaRandom()
  ..seed(KeyParameter(Platform.instance.platformEntropySource().getBytes(32)));
