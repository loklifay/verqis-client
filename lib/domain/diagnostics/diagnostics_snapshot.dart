import 'package:meta/meta.dart';

/// Fixed order, so two snapshots compare with `diff`.
enum DiagnosticsTopic {
  versions('Versions'),
  service('Service'),
  tunnel('Tunnel'),
  sessions('Recent sessions'),

  fallback('Connection attempts'),

  networkCheck('Network check'),
  serverSpeed('Server speed'),

  killSwitch('Kill switch'),
  dns('DNS'),
  splitTunnel('Split tunneling'),
  network('Network'),
  policy('Policy'),
  dpi('DPI bypass'),

  geo('Geo tables'),

  servers('Servers'),

  /// The failures that break an assumption of this build, apart from the world
  /// saying no.
  failures('Unexpected failures'),

  /// Programs that crashed or hung, service panics, and setup runs.
  crashes('Crashes and installs'),

  logs('Logs');

  const DiagnosticsTopic(this.title);

  /// English in every locale, so snapshots compare between machines.
  final String title;
}

@immutable
final class DiagnosticsSection {
  const DiagnosticsSection(this.topic, this.lines) : absence = null;

  /// An empty section is indistinguishable from a broken collector.
  const DiagnosticsSection.absent(this.topic, String reason)
    : lines = const [],
      absence = reason;

  final DiagnosticsTopic topic;
  final List<String> lines;
  final String? absence;
}

@immutable
final class DiagnosticsSnapshot {
  const DiagnosticsSnapshot({
    required this.collectedAt,
    required this.sections,
  });

  final DateTime collectedAt;
  final List<DiagnosticsSection> sections;

  /// Plain text, never an archive, so it can be read before it is handed over.
  String get text {
    final out = StringBuffer()
      ..writeln('Verqis diagnostics')
      ..writeln('Collected ${diagnosticsStamp(collectedAt)}');
    for (final section in sections) {
      out
        ..writeln()
        ..writeln('== ${section.topic.title} ==');
      if (section.absence case final String reason) {
        out.writeln(reason);
        continue;
      }
      for (final line in section.lines) {
        out.writeln(line);
      }
    }
    return out.toString();
  }
}

/// A label longer than [_labelWidth] keeps one space rather than pushing the
/// whole column out.
String diagnosticsRow(String label, Object? value) =>
    '${label.padRight(_labelWidth)} $value';

const int _labelWidth = 15;

/// The application and the service count from different moments, so the two
/// blocks are never summed.
List<String> diagnosticsFailureBlock(
  String source,
  int total,
  List<String> rows,
) {
  if (total == 0) return ['$source: none'];
  final kept = rows.length < total ? ', the last ${rows.length} kept' : '';
  return ['$source, $total since it started$kept', ...rows];
}

String diagnosticsFailureRow(DateTime at, String scope, String kind) =>
    '${diagnosticsStamp(at)}  ${scope.padRight(_scopeWidth)} $kind';

const int _scopeWidth = 12;

/// UTC: two snapshots from two time zones must still order.
String diagnosticsStamp(DateTime moment) {
  final utc = moment.toUtc();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
      '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)} UTC';
}
