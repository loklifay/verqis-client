/// The `NOTICES` format, shared with `tool/build_licenses.dart`, in plain
/// Dart because the generator runs under `dart run`.
library;

/// The only entry that is not a third-party notice.
const String applicationComponent = 'Verqis';

/// Exactly eighty: shorter dash runs occur inside licence texts.
final String noticesSeparator = ''.padRight(80, '-');

class LicenseNotice {
  const LicenseNotice({required this.components, required this.text});

  final List<String> components;
  final String text;
}

String renderNotices(Map<String, Set<String>> byText) {
  final List<MapEntry<String, Set<String>>> entries = byText.entries.toList()
    ..sort((a, b) {
      final String first = _sortKey(a.value);
      final String second = _sortKey(b.value);
      if (first == second) return 0;
      if (first == applicationComponent) return -1;
      if (second == applicationComponent) return 1;
      return first.toLowerCase().compareTo(second.toLowerCase());
    });

  final StringBuffer buffer = StringBuffer();
  for (final MapEntry<String, Set<String>> entry in entries) {
    for (final String component
        in entry.value.toList()..sort(_applicationFirst)) {
      buffer.writeln(component);
    }
    buffer
      ..writeln()
      ..writeln(entry.key)
      ..writeln(noticesSeparator);
  }
  return buffer.toString();
}

/// A malformed entry is dropped.
List<LicenseNotice> parseNotices(String source) {
  final List<LicenseNotice> notices = <LicenseNotice>[];
  for (final String block in source.split('\n$noticesSeparator')) {
    final String entry = block.trim();
    if (entry.isEmpty) continue;

    final int blank = entry.indexOf('\n\n');
    if (blank < 0) continue;

    final List<String> components = entry
        .substring(0, blank)
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (components.isEmpty) continue;

    notices.add(
      LicenseNotice(
        components: components,
        text: entry.substring(blank + 2).trim(),
      ),
    );
  }
  return notices;
}

String _sortKey(Set<String> components) =>
    components.contains(applicationComponent)
    ? applicationComponent
    : (components.toList()..sort()).first;

int _applicationFirst(String a, String b) {
  if (a == b) return 0;
  if (a == applicationComponent) return -1;
  if (b == applicationComponent) return 1;
  return a.compareTo(b);
}
