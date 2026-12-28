import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('l10n');

/// Messages of one locale. A template is text and the positions of arguments,
/// in the order they are written out.
final class MessageTable {
  const MessageTable(this.strings, this.templates);

  final List<String> strings;

  final List<List<Object>> templates;
}

/// The tables of every locale but English, read from the assets by language
/// code. The snapshot would otherwise carry all of them.
final Map<String, MessageTable> _tables = {};

final Map<String, Future<void>> _reading = {};

/// Written by `tool/gen_l10n.dart` next to the generated classes.
String stringTableAsset(String languageCode) =>
    'assets/l10n/app_$languageCode.json';

/// Null once the table is in memory, the caller then needs no await.
Future<void>? readStringTable(
  String languageCode, {
  required MessageTable like,
  AssetBundle? bundle,
}) {
  if (_tables.containsKey(languageCode)) return null;
  return _reading[languageCode] ??=
      _read(languageCode, like, bundle ?? rootBundle).whenComplete(() {
        // An arrow would hand the removed future back, which then awaits itself.
        _reading.remove(languageCode);
      });
}

Future<void> _read(
  String languageCode,
  MessageTable like,
  AssetBundle bundle,
) async {
  final asset = stringTableAsset(languageCode);
  try {
    storeStringTable(languageCode, await bundle.loadString(asset), like: like);
  } on Object catch (error, stackTrace) {
    _logger.error(
      'No strings from $asset, English stands in',
      error,
      stackTrace,
    );
  }
}

/// Throws [FormatException] unless the table holds as many messages as [like],
/// and each template takes the same arguments.
void storeStringTable(
  String languageCode,
  String json, {
  required MessageTable like,
}) {
  if (jsonDecode(json)
      case {
        'strings': final List<Object?> strings,
        'templates': final List<Object?> templates,
      }
      when strings.length == like.strings.length &&
          templates.length == like.templates.length) {
    _tables[languageCode] = MessageTable(
      List<String>.unmodifiable(
        strings.map(
          (value) => value is String
              ? value
              : throw FormatException('Not a string: $value', languageCode),
        ),
      ),
      List<List<Object>>.unmodifiable([
        for (final (index, template) in templates.indexed)
          _template(template, like.templates[index]),
      ]),
    );
    return;
  }
  throw FormatException(
    'Not a table of ${like.strings.length} strings'
    ' and ${like.templates.length} templates',
    languageCode,
  );
}

List<Object> _template(Object? template, List<Object> like) {
  if (template is List<Object?>) {
    final pieces = List<Object>.unmodifiable(
      template.where((piece) => piece is String || piece is int),
    );
    if (pieces.length == template.length &&
        setEquals(_positions(pieces), _positions(like))) {
      return pieces;
    }
  }
  throw FormatException('Not a template like $like', template);
}

Set<int> _positions(List<Object> template) => template.whereType<int>().toSet();

String fillTemplate(List<Object> template, List<Object> arguments) {
  final filled = StringBuffer();
  for (final piece in template) {
    filled.write(piece is int ? arguments[piece] : piece);
  }
  return filled.toString();
}

/// [fallback] answers for a table nobody has read yet.
T withStringTable<T>(
  String languageCode,
  T Function(MessageTable table) create,
  T Function() fallback,
) {
  final table = _tables[languageCode];
  if (table != null) return create(table);
  _logger.warning('Strings of $languageCode asked before they were read');
  return fallback();
}
