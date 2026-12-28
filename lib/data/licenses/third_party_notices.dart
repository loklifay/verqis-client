import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import 'notices_format.dart';

export 'notices_format.dart'
    show LicenseNotice, applicationComponent, noticesSeparator;

part 'third_party_notices.g.dart';

const AppLogger _logger = AppLogger('licenses');

/// Written by `tool/build_licenses.dart` for everything outside pub, whose
/// packages Flutter registers from `NOTICES` itself.
const String thirdPartyAsset = 'assets/licenses/third_party.txt';

void registerThirdPartyNotices(AssetBundle bundle) {
  LicenseRegistry.addLicense(() async* {
    for (final LicenseNotice notice in await loadThirdPartyNotices(bundle)) {
      yield LicenseEntryWithLineBreaks(notice.components, notice.text);
    }
  });
}

/// A missing asset yields an empty list, the pub half still shows.
Future<List<LicenseNotice>> loadThirdPartyNotices(AssetBundle bundle) async {
  final String text;
  try {
    text = await bundle.loadString(thirdPartyAsset);
  } on FlutterError catch (error) {
    _logger.warning('No $thirdPartyAsset in this build', error);
    return const <LicenseNotice>[];
  }
  return parseNotices(text);
}

sealed class LicenseLine {
  const LicenseLine();
}

final class LicenseHeading extends LicenseLine {
  const LicenseHeading(this.components);

  final List<String> components;
}

final class LicenseBody extends LicenseLine {
  const LicenseBody(this.paragraph);

  final LicenseParagraph paragraph;
}

/// The application's licence first, then components by name. Kept alive:
/// collecting the registry decompresses 1.5 MB of `NOTICES`.
@Riverpod(keepAlive: true)
Future<List<LicenseLine>> licenseDocument(Ref ref) async {
  final List<LicenseEntry> entries = await LicenseRegistry.licenses.toList();
  entries.sort((a, b) {
    final String first = _titleOf(a);
    final String second = _titleOf(b);
    if (first == applicationComponent) return -1;
    if (second == applicationComponent) return 1;
    return first.toLowerCase().compareTo(second.toLowerCase());
  });

  return <LicenseLine>[
    for (final LicenseEntry entry in entries) ...<LicenseLine>[
      LicenseHeading(entry.packages.toList()),
      for (final LicenseParagraph paragraph in entry.paragraphs)
        LicenseBody(paragraph),
    ],
  ];
}

String _titleOf(LicenseEntry entry) =>
    entry.packages.isEmpty ? '' : entry.packages.first;

const String licenseFileName = 'verqis-licences.txt';

/// Rendered from the parsed registry, so paragraph line breaks are joined and
/// indents are three spaces per level.
String renderLicenseDocument(List<LicenseLine> document) {
  final StringBuffer buffer = StringBuffer();
  for (final LicenseLine line in document) {
    switch (line) {
      case LicenseHeading(:final components):
        if (buffer.isNotEmpty) buffer.writeln(noticesSeparator);
        for (final String component in components) {
          buffer.writeln(component);
        }
        buffer.writeln();
      case LicenseBody(:final paragraph):
        final int indent = paragraph.indent;
        buffer
          ..writeln(
            indent == LicenseParagraph.centeredIndent
                ? paragraph.text
                : '${''.padRight(indent * 3)}${paragraph.text}',
          )
          ..writeln();
    }
  }
  if (buffer.isNotEmpty) buffer.writeln(noticesSeparator);
  return buffer.toString();
}
