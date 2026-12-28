import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive_io.dart';

/// [replaced] goes in place of the folder's own files under those names.
typedef ZippedFolder = ({
  Directory folder,
  String target,
  Map<String, File> replaced,
});

/// Files that folders share are deflated once.
Future<void> zipFolders(
  List<ZippedFolder> folders, {
  Iterable<String> unshipped = const <String>[],
}) async {
  final Set<String> left = unshipped.toSet();
  final List<Map<String, FileSystemEntity>> contents =
      <Map<String, FileSystemEntity>>[
        for (final ZippedFolder one in folders) _entries(one, left),
      ];
  final Map<String, _Deflated> deflated = await _deflateAll(<String>{
    for (final Map<String, FileSystemEntity> entries in contents)
      for (final FileSystemEntity entry in entries.values)
        if (entry is File) entry.path,
  });

  for (final (int index, ZippedFolder one) in folders.indexed) {
    final ZipFileEncoder encoder = ZipFileEncoder()..create(one.target);
    try {
      for (final MapEntry(key: name, value: entry) in contents[index].entries) {
        final _Deflated? content = deflated[entry.path];
        final ArchiveFile file = content == null
            ? ArchiveFile.directory(name)
            : (ArchiveFile.file(name, content.originalLength, content)
                ..compression = CompressionType.deflate
                ..crc32 = content.crc32);
        final FileStat stat = entry.statSync();
        encoder.addArchiveFile(
          file
            ..lastModTime = stat.modified.millisecondsSinceEpoch ~/ 1000
            ..mode = stat.mode,
        );
      }
    } finally {
      await encoder.close();
    }
  }
}

Map<String, FileSystemEntity> _entries(ZippedFolder zipped, Set<String> left) {
  final Directory folder = zipped.folder;
  return <String, FileSystemEntity>{
    for (final FileSystemEntity entity in folder.listSync(recursive: true))
      if (entity is Directory ||
          entity is File &&
              !(entity.parent.path == folder.path &&
                  left.contains(entity.uri.pathSegments.last)))
        entity.path.substring(folder.path.length + 1).replaceAll(r'\', '/'):
            entity,
    ...zipped.replaced,
  };
}

const int _batchBytes = 1 << 20;

Future<Map<String, _Deflated>> _deflateAll(Set<String> paths) async {
  final List<(String, int)> sized = <(String, int)>[
    for (final String path in paths) (path, File(path).lengthSync()),
  ]..sort((left, right) => right.$2.compareTo(left.$2));
  final List<List<String>> batches = <List<String>>[];
  var room = 0;
  for (final (String path, int length) in sized) {
    if (batches.isEmpty || length > room) {
      batches.add(<String>[]);
      room = _batchBytes;
    }
    batches.last.add(path);
    room -= length;
  }

  final Map<String, _Deflated> deflated = <String, _Deflated>{};
  var next = 0;
  Future<void> worker() async {
    while (next < batches.length) {
      final List<String> batch = batches[next++];
      final List<_Deflated> done = await Isolate.run(
        () => <_Deflated>[for (final String path in batch) _deflate(path)],
      );
      deflated.addAll(Map<String, _Deflated>.fromIterables(batch, done));
    }
  }

  await Future.wait(<Future<void>>[
    for (
      var i = 0;
      i < math.min(Platform.numberOfProcessors, batches.length);
      i++
    )
      worker(),
  ]);
  return deflated;
}

_Deflated _deflate(String path) {
  final Uint8List original = File(path).readAsBytesSync();
  return _Deflated(
    Deflate(original, level: DeflateLevel.bestCompression).getBytes(),
    originalLength: original.length,
    crc32: getCrc32(original),
  );
}

/// Already deflated, so the encoder writes it as it is.
final class _Deflated extends FileContent {
  _Deflated(this.deflated, {required this.originalLength, required this.crc32});

  final Uint8List deflated;
  final int originalLength;
  final int crc32;

  @override
  int get length => deflated.length;

  @override
  bool get isCompressed => true;

  @override
  InputStream getStream({bool decompress = true}) {
    if (decompress) throw UnsupportedError('Only the deflated bytes are kept.');
    return InputMemoryStream(deflated);
  }

  @override
  void write(OutputStream output) => output.writeBytes(deflated);

  @override
  Future<void> close() async {}

  @override
  void closeSync() {}
}
