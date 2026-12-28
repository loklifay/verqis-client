// Translates the bypass sets of the router's stand into the XRay outbounds the
// app would write for them, for `bun tools/stand.ts dpi`.
//
//   dart run tool/xray_dpi_outbounds.dart <cases.json> <out.json>

import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/config/xray_dpi.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';

void main(List<String> arguments) {
  if (arguments.length != 2) {
    stderr.writeln(
      'usage: dart run tool/xray_dpi_outbounds.dart <cases.json> <out.json>',
    );
    exit(64);
  }
  final cases = jsonDecode(File(arguments[0]).readAsStringSync());
  if (cases is! List<Object?>) {
    stderr.writeln('${arguments[0]} is not a list of cases');
    exit(65);
  }
  final outbounds = <String, Object?>{
    for (final one in cases)
      if (one case {
        'name': final String name,
        'strategy': final Map<String, Object?> strategy,
      })
        name: xrayDpiOutbound(decodeDpiStrategy(strategy), onDesktop: true),
  };
  File(arguments[1]).writeAsStringSync(jsonEncode(outbounds));
}
