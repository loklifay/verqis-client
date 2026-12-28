/// Why a release was withdrawn, a word the signed manifest carries. A word a
/// later release adds reads as [other].
enum RetractionReason {
  security,
  connection,
  data,
  other;

  static RetractionReason parse(String word) => switch (word) {
    'security' => security,
    'connection' => connection,
    'data' => data,
    _ => other,
  };
}
