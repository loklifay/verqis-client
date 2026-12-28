import 'dart:convert';

import 'package:meta/meta.dart';

import '../../core/logging/app_logger.dart';
import 'service_availability.dart';

const AppLogger _logger = AppLogger('services');

/// What the services said of a server the last time it was asked about.
@immutable
final class ServiceMark {
  const ServiceMark({required this.at, required this.answers});

  final DateTime at;
  final List<ServiceAnswer> answers;

  ServiceReach? reachOf(CheckedService service) =>
      answers.where((answer) => answer.service == service).firstOrNull?.reach;
}

/// By server id.
String encodeServiceMarks(Map<String, ServiceMark> marks) => jsonEncode({
  for (final MapEntry(key: id, value: mark) in marks.entries)
    id: {
      'at': mark.at.toUtc().toIso8601String(),
      'answers': {
        for (final (:service, :reach, :region) in mark.answers)
          service.name: [reach.name, ?region],
      },
    },
});

/// An entry that does not read is dropped alone: the next check writes it anew.
Map<String, ServiceMark> decodeServiceMarks(String? text) {
  if (text == null) return const {};
  final Object? document;
  try {
    document = jsonDecode(text);
  } on FormatException catch (error, stackTrace) {
    _logger.warning('The service marks did not read', error, stackTrace);
    return const {};
  }
  if (document is! Map<String, Object?>) return const {};
  return {
    for (final MapEntry(key: id, value: entry) in document.entries)
      if (entry case {
        'at': final String at,
        'answers': final Map<String, Object?> answers,
      })
        if (DateTime.tryParse(at) case final moment?)
          id: ServiceMark(
            at: moment,
            answers: [
              for (final service in CheckedService.values)
                if (answers[service.name] case [
                  final String name,
                  ...final rest,
                ])
                  if (ServiceReach.values.asNameMap()[name] case final reach?)
                    (
                      service: service,
                      reach: reach,
                      region: switch (rest) {
                        [final String region] => region,
                        _ => null,
                      },
                    ),
            ],
          ),
  };
}
