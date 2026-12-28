import 'package:flutter/services.dart' show rootBundle;

Future<String> loadScriptAsset(String key) => rootBundle.loadString(key);
