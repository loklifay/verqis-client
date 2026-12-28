// Fetches the country flags a server can be marked with.
//
//   dart run tool/fetch_flags.dart

import 'dart:io';

import 'fetch_common.dart';
import 'script_support.dart';

const String host = 'flagcdn.com';

const String size = 'w80';

const String directory = 'assets/flags';

/// Every two-letter code flagcdn draws, `xk`, `eu` and `un` included.
const List<String> countries = <String>[
  'ad', 'ae', 'af', 'ag', 'ai', 'al', 'am', 'ao', 'aq', 'ar', //
  'as', 'at', 'au', 'aw', 'ax', 'az', 'ba', 'bb', 'bd', 'be',
  'bf', 'bg', 'bh', 'bi', 'bj', 'bl', 'bm', 'bn', 'bo', 'bq',
  'br', 'bs', 'bt', 'bv', 'bw', 'by', 'bz', 'ca', 'cc', 'cd',
  'cf', 'cg', 'ch', 'ci', 'ck', 'cl', 'cm', 'cn', 'co', 'cr',
  'cu', 'cv', 'cw', 'cx', 'cy', 'cz', 'de', 'dj', 'dk', 'dm',
  'do', 'dz', 'ec', 'ee', 'eg', 'eh', 'er', 'es', 'et', 'eu',
  'fi', 'fj', 'fk', 'fm', 'fo', 'fr', 'ga', 'gb', 'gd', 'ge',
  'gf', 'gg', 'gh', 'gi', 'gl', 'gm', 'gn', 'gp', 'gq', 'gr',
  'gs', 'gt', 'gu', 'gw', 'gy', 'hk', 'hm', 'hn', 'hr', 'ht',
  'hu', 'id', 'ie', 'il', 'im', 'in', 'io', 'iq', 'ir', 'is',
  'it', 'je', 'jm', 'jo', 'jp', 'ke', 'kg', 'kh', 'ki', 'km',
  'kn', 'kp', 'kr', 'kw', 'ky', 'kz', 'la', 'lb', 'lc', 'li',
  'lk', 'lr', 'ls', 'lt', 'lu', 'lv', 'ly', 'ma', 'mc', 'md',
  'me', 'mf', 'mg', 'mh', 'mk', 'ml', 'mm', 'mn', 'mo', 'mp',
  'mq', 'mr', 'ms', 'mt', 'mu', 'mv', 'mw', 'mx', 'my', 'mz',
  'na', 'nc', 'ne', 'nf', 'ng', 'ni', 'nl', 'no', 'np', 'nr',
  'nu', 'nz', 'om', 'pa', 'pe', 'pf', 'pg', 'ph', 'pk', 'pl',
  'pm', 'pn', 'pr', 'ps', 'pt', 'pw', 'py', 'qa', 're', 'ro',
  'rs', 'ru', 'rw', 'sa', 'sb', 'sc', 'sd', 'se', 'sg', 'sh',
  'si', 'sj', 'sk', 'sl', 'sm', 'sn', 'so', 'sr', 'ss', 'st',
  'sv', 'sx', 'sy', 'sz', 'tc', 'td', 'tf', 'tg', 'th', 'tj',
  'tk', 'tl', 'tm', 'tn', 'to', 'tr', 'tt', 'tv', 'tw', 'tz',
  'ua', 'ug', 'um', 'un', 'us', 'uy', 'uz', 'va', 'vc', 've',
  'vg', 'vi', 'vn', 'vu', 'wf', 'ws', 'xk', 'ye', 'yt', 'za',
  'zm', 'zw',
];

Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) {
    fail('Usage: dart run tool/fetch_flags.dart');
  }
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }

  final target = Directory(directory);
  await target.create(recursive: true);

  final client = HttpClient();
  var written = 0;
  try {
    for (final country in countries) {
      final uri = Uri.https(host, '/$size/$country.png');
      final bytes = await download(uri, httpClient: client);
      await File('$directory/$country.png').writeAsBytes(bytes, flush: true);
      written += bytes.length;
    }
  } finally {
    client.close();
  }

  stdout.writeln(
    '${countries.length} flags in $directory — $written bytes in total',
  );
}
