/// The names on a server that Verqis invented and older clients wrote as
/// `amnezia`. They are recognised and replaced whenever the client writes the
/// thing again. What the original shares keeps its name.
library;

import '../../domain/protocol/vpn_protocol.dart';

/// Verqis's own files, on the machine and inside a container alike.
const String verqisDirectory = '/opt/verqis';

/// Where older clients kept them, beside the original's own.
const String legacyVerqisDirectory = '/opt/amnezia';

/// [path] as an older client wrote it. Any other path is returned as is.
String legacyPathOf(String path) => path.startsWith('$verqisDirectory/')
    ? '$legacyVerqisDirectory${path.substring(verqisDirectory.length)}'
    : path;

/// A shell `test` that holds for [path] or for where an older client put it.
String testEitherPath(String flag, String path) =>
    '{ test $flag $path || test $flag ${legacyPathOf(path)}; }';

/// Sets `$variable` to [path], or to its legacy twin where only that exists.
String pickEitherPath(String variable, String path) =>
    '$variable=$path; [ -e "\$$variable" ] || '
    '[ ! -e ${legacyPathOf(path)} ] || $variable=${legacyPathOf(path)}';

const String _labelPrefix = 'verqis-';
const String _legacyLabelPrefix = 'amnezia-';

/// The rule label an older client wrote for [label].
String legacyRuleLabelOf(String label) => label.startsWith(_labelPrefix)
    ? '$_legacyLabelPrefix${label.substring(_labelPrefix.length)}'
    : label;

/// Every tag a rule of [label] for [container] can carry, the current one
/// first: an older client wrote the legacy label and, for a container Verqis
/// renamed, the legacy name.
List<String> ruleTagsOf(String label, String container) {
  final legacyContainer = DockerContainer.fromWireName(container)
      ?.legacyWireName;
  final labels = {label, legacyRuleLabelOf(label)};
  return [
    for (final name in {container, ?legacyContainer})
      for (final each in labels) '$each:$name:',
  ];
}
