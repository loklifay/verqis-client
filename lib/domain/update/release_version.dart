import 'package:meta/meta.dart';

/// `2026.9.27+1`, ordered as the service compares it with the installed
/// window's version resource.
@immutable
final class ReleaseVersion implements Comparable<ReleaseVersion> {
  const ReleaseVersion(this.year, this.month, this.day, this.build);

  final int year;
  final int month;
  final int day;
  final int build;

  static ReleaseVersion? parse(String text) {
    final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$')
        .firstMatch(text.trim());
    if (match == null) return null;
    return ReleaseVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      int.parse(match.group(4) ?? '0'),
    );
  }

  bool isNewerThan(ReleaseVersion other) => compareTo(other) > 0;

  @override
  int compareTo(ReleaseVersion other) => switch ((
    year.compareTo(other.year),
    month.compareTo(other.month),
    day.compareTo(other.day),
  )) {
    (final byYear, _, _) when byYear != 0 => byYear,
    (_, final byMonth, _) when byMonth != 0 => byMonth,
    (_, _, final byDay) when byDay != 0 => byDay,
    _ => build.compareTo(other.build),
  };

  @override
  bool operator ==(Object other) =>
      other is ReleaseVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(year, month, day, build);

  /// The build only where it tells two releases of one day apart.
  @override
  String toString() =>
      build == 0 ? '$year.$month.$day' : '$year.$month.$day+$build';
}
