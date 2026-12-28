import '../../core/logging/app_logger.dart';
import '../storage/digest_file_store.dart';

final RegExp _fileName = RegExp(r'^([0-9a-f]{64})\.list$');

final RegExp _namedInConfig = RegExp(r'"kind":"list","value":"([0-9a-f]{64})"');

/// The list files a session's config names, read off its text.
Set<String> ruleListsInConfig(String config) => {
  for (final match in _namedInConfig.allMatches(config)) ?match.group(1),
};

/// The list files by the SHA-256 of their bytes, a sibling of `geo-provider`.
/// A contract with `GeoTables.kt`, whose router reads `filesDir/rule-lists`.
final class RuleListStore extends DigestFileStore<String> {
  RuleListStore(super.root)
    : super(
        directoryName: directoryName,
        nameOf: fileName,
        keyOf: _keyOf,
        digestOf: _digestOf,
        logger: const AppLogger('rules'),
        one: 'A rule list file',
        all: 'The rule list files',
      );

  static const String directoryName = 'rule-lists';

  static String fileName(String digest) => '$digest.list';

  static String _digestOf(String digest) => digest;

  static String? _keyOf(String name) => _fileName.firstMatch(name)?.group(1);
}
