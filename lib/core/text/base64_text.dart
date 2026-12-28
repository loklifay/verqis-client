import 'dart:convert';

/// Padding left as `=`, as `%3D` from a link's user info, or not at all.
final RegExp _padding = RegExp(r'(=|%3[dD])+$');

/// Both alphabets, with or without padding. Null unless it is UTF-8 text.
String? base64Text(String value) {
  var normalized = value
      .replaceAll(RegExp(r'\s'), '')
      .replaceFirst(_padding, '')
      .replaceAll('-', '+')
      .replaceAll('_', '/');
  normalized += '=' * ((4 - normalized.length % 4) % 4);
  try {
    return utf8.decode(base64.decode(normalized));
  } on FormatException {
    return null;
  }
}
