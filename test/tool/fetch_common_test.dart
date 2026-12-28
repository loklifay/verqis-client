import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/fetch_common.dart';
import '../../tool/fetch_split_tunnel.dart';
import '../../tool/fetch_wintun.dart';
import '../../tool/windows_arch.dart';

void main() {
  late Directory root;
  late HttpServer server;
  late Map<String, List<int>> served;
  late List<String> asked;
  late Set<int> connections;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('fetch_common');
    served = <String, List<int>>{};
    asked = <String>[];
    connections = <int>{};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      asked.add(request.uri.path);
      if (request.connectionInfo?.remotePort case final port?) {
        connections.add(port);
      }
      request.response.add(served[request.uri.path] ?? const <int>[]);
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    root.deleteSync(recursive: true);
  });

  Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');
  String into(WindowsArch arch) => '${root.path}/${arch.go}';
  List<String> written() => <String>[
    for (final file in root.listSync(recursive: true).whereType<File>())
      file.path.substring(root.path.length + 1).replaceAll(r'\', '/'),
  ]..sort();

  /// An archive with a library for each of [architectures], served as wintun's.
  Future<String> serveWintun(List<WindowsArch> architectures) {
    final archive = Archive();
    for (final arch in architectures) {
      archive.addFile(
        ArchiveFile.string('wintun/bin/${arch.go}/wintun.dll', arch.name),
      );
    }
    final bytes = ZipEncoder().encode(archive);
    served['/wintun.zip'] = bytes;
    return sha256Of(bytes);
  }

  /// The three files of each architecture, with the digests they are known by.
  Future<Map<WindowsArch, Map<String, String>>> serveSplitTunnel() async {
    final digests = <WindowsArch, Map<String, String>>{};
    for (final arch in WindowsArch.values) {
      final files = digests[arch] = <String, String>{};
      for (final name in <String>['driver.sys', 'driver.cat', 'driver.inf']) {
        final bytes = utf8.encode('${arch.name} $name');
        served['/${arch.mullvad}/split-tunnel/$name'] = bytes;
        files[name] = await sha256Of(bytes);
      }
    }
    return digests;
  }

  group('the drivers of both architectures', () {
    test('take seven downloads, the split tunnel on one connection', () async {
      final wintun = await serveWintun(WindowsArch.values);
      final splitTunnel = await serveSplitTunnel();

      await fetchWintun(
        WindowsArch.values,
        from: at('/wintun.zip'),
        digest: wintun,
        into: into,
      );
      connections.clear();
      await fetchSplitTunnel(splitTunnel, from: at('/'), into: into);

      expect(asked, hasLength(7));
      expect(asked.toSet(), hasLength(7));
      expect(connections, hasLength(1));
      expect(written(), hasLength(8));
      for (final arch in WindowsArch.values) {
        expect(File('${into(arch)}/wintun.dll').readAsStringSync(), arch.name);
        expect(
          File('${into(arch)}/driver.sys').readAsStringSync(),
          '${arch.name} driver.sys',
        );
      }
    });

    test('are asked for with --all, and one with --arch', () {
      final (both, version) = takeArchitectures(<String>['--all', '0.14.1']);
      expect(both, WindowsArch.values);
      expect(version, <String>['0.14.1']);
      final (architectures, rest) = takeArchitectures(<String>[
        '--arch',
        'arm64',
      ]);
      expect(architectures, <WindowsArch>[WindowsArch.arm64]);
      expect(rest, isEmpty);
      expect(takeArchitectures(const <String>[]).$1, <WindowsArch>[
        WindowsArch.x64,
      ]);
    });
  });

  group('one architecture', () {
    test('leaves the other alone', () async {
      await fetchWintun(
        const <WindowsArch>[WindowsArch.arm64],
        from: at('/wintun.zip'),
        digest: await serveWintun(WindowsArch.values),
        into: into,
      );

      expect(written(), <String>['arm64/wintun.dll']);
    });
  });

  group('nothing is written', () {
    test('when the archive lacks the library of one architecture', () async {
      final digest = await serveWintun(const <WindowsArch>[WindowsArch.x64]);

      await expectLater(
        fetchWintun(
          WindowsArch.values,
          from: at('/wintun.zip'),
          digest: digest,
          into: into,
        ),
        throwsA(
          isA<FetchFailure>().having(
            (failure) => failure.message,
            'message',
            contains('wintun/bin/arm64/wintun.dll'),
          ),
        ),
      );
      expect(written(), isEmpty);
    });

    test('when the archive is not the one known', () async {
      await serveWintun(WindowsArch.values);

      await expectLater(
        fetchWintun(
          WindowsArch.values,
          from: at('/wintun.zip'),
          digest: '0' * 64,
          into: into,
        ),
        throwsA(isA<FetchFailure>()),
      );
      expect(written(), isEmpty);
    });

    test('when only the last file has another digest', () async {
      final digests = await serveSplitTunnel();
      served['/${WindowsArch.arm64.mullvad}/split-tunnel/driver.inf'] = utf8
          .encode('replaced');

      await expectLater(
        fetchSplitTunnel(digests, from: at('/'), into: into),
        throwsA(
          isA<FetchFailure>().having(
            (failure) => failure.message,
            'message',
            contains('driver.inf of arm64'),
          ),
        ),
      );
      expect(asked, hasLength(6));
      expect(written(), isEmpty);
    });
  });
}
