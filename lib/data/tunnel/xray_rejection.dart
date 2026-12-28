import 'package:meta/meta.dart';

import '../config/json_read.dart';

@immutable
final class XrayRejection {
  const XrayRejection({
    required this.section,
    this.tag = '',
    this.message = '',
  });

  /// Null where the answer names no section.
  static XrayRejection? fromJson(Map<String, Object?> json) {
    final section = readString(json, 'section');
    if (section == null || section.isEmpty) return null;
    return XrayRejection(
      section: section,
      tag: readString(json, 'tag') ?? '',
      message: readString(json, 'message') ?? '',
    );
  }

  /// `outbounds`, `routing`, or `document` where no one part accounts for it.
  final String section;

  final String tag;

  /// Quotes the document, servers included: for the log, never the screen.
  final String message;

  @override
  bool operator ==(Object other) =>
      other is XrayRejection &&
      other.section == section &&
      other.tag == tag &&
      other.message == message;

  @override
  int get hashCode => Object.hash(section, tag, message);

  @override
  String toString() => 'XrayRejection($section, $tag)';
}
