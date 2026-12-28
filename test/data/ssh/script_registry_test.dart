import 'dart:io';

import 'package:verqis_client/data/install/awg_source_image.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('server scripts', () {
    const registry = ScriptRegistry();

    test('every shared script is in the bundle', () async {
      for (final script in SharedScript.values) {
        expect(await registry.shared(script), isNotEmpty, reason: script.name);
      }
    });

    test('every installable container brings its own scripts', () async {
      for (final container in [
        DockerContainer.awg2,
        DockerContainer.awg,
        DockerContainer.wireGuard,
      ]) {
        for (final script in ContainerScript.values) {
          expect(
            await registry.forContainer(script, container),
            isNotEmpty,
            reason: '${container.wireName} ${script.name}',
          );
        }
      }
    });

    test('the AmneziaWG containers do not share a folder', () {
      expect(scriptFolder(DockerContainer.awg2), 'awg');
      expect(scriptFolder(DockerContainer.awg), 'awg_legacy');
      expect(scriptFolder(DockerContainer.wireGuard), 'wireguard');
    });

    test('the second entrance reads the folder of the first', () {
      expect(scriptFolder(DockerContainer.awgAlt), 'awg');
    });

    test('scripts arrive without carriage returns', () async {
      final script = await registry.shared(SharedScript.installDocker);

      expect(script.contains('\r'), isFalse);
    });
  });

  group('the scripts of the second entrance', () {
    const registry = ScriptRegistry();

    Future<String> derived(ContainerScript script) =>
        registry.forContainer(script, DockerContainer.awgAlt);

    test('keep no trace of the first entrance', () async {
      for (final script in ContainerScript.values) {
        final text = await derived(script);

        expect(text, isNot(contains('/opt/amnezia/awg/')), reason: script.name);
        expect(text, isNot(contains('awg0')), reason: script.name);
      }
    });

    test('differ from those of the first only where a path does', () async {
      for (final script in ContainerScript.values) {
        final first = await registry.forContainer(script, DockerContainer.awg2);
        final second = await derived(script);
        final carriesPaths =
            script == ContainerScript.configureContainer ||
            script == ContainerScript.startup;

        expect(
          second == first,
          carriesPaths ? isFalse : isTrue,
          reason: script.name,
        );
      }
    });
  });
  test(
    'the WireGuard image keeps its tools off the path a host confines',
    () async {
      final dockerfile = await const ScriptRegistry().dockerfileFor(
        DockerContainer.wireGuard,
      );

      expect(
        dockerfile,
        contains('mv /usr/bin/wg /usr/bin/wg-quick /usr/local/bin/'),
      );
    },
  );
  test('every image that sends UDP itself carries ethtool', () async {
    for (final container in [
      DockerContainer.awg2,
      DockerContainer.awg,
      DockerContainer.awgAlt,
      DockerContainer.xray,
    ]) {
      expect(
        await const ScriptRegistry().dockerfileFor(container),
        contains(' ethtool '),
        reason: container.wireName,
      );
    }
  });
  group('the AmneziaWG Dockerfile', () {
    const registry = ScriptRegistry();

    test('builds the pinned module with the patch on every machine', () async {
      final compiled = await registry.dockerfileFor(DockerContainer.awg2);

      expect(compiled, isNot(contains('FROM docker.io/amneziavpn')));
      expect(
        compiled,
        contains(
          'go mod download github.com/amnezia-vpn/amneziawg-go/v3@$awgGoTag',
        ),
      );
      expect(compiled, contains('cp -R /patch/. /awg/'));
      expect(compiled, contains('--branch $awgToolsTag'));
      expect(compiled, isNot(contains('alpine:3.19')));
    });

    test('names the engine, the patch and Go on the image', () async {
      final compiled = await registry.dockerfileFor(DockerContainer.awg2);

      expect(compiled, contains('${AwgImageLabels.engine}="$awgGoTag"'));
      expect(
        compiled,
        contains('${AwgImageLabels.patch}="$awgEnginePatchRevision"'),
      );
      expect(compiled, contains('${AwgImageLabels.go}="$awgBuildGo"'));
    });

    test('keeps everything after the base image as the original', () async {
      final original = await registry.forContainer(
        ContainerScript.dockerfile,
        DockerContainer.awg2,
      );
      final compiled = await registry.dockerfileFor(DockerContainer.awg2);

      expect(compiled, endsWith(original.substring(original.indexOf('\n'))));
    });

    test('is compiled for the second entrance too', () async {
      expect(
        await registry.dockerfileFor(DockerContainer.awgAlt),
        contains('@$awgGoTag'),
      );
    });
  });

  group('the patched engine files the AmneziaWG image is built with', () {
    const registry = ScriptRegistry();

    test('are all of them, and nothing that is not one', () {
      final root = Directory(awgEngineServerRoot);
      final present = <String>[
        for (final entry in root.listSync(recursive: true))
          if (entry is File)
            entry.path
                .substring(root.path.length + 1)
                .replaceAll(Platform.pathSeparator, '/'),
      ]..sort();

      expect(present, <String>[...awgEngineServerSources]..sort());
    });

    test('ride in the bundle', () {
      expect(
        _bundledUnder(awgEngineServerRoot),
        <String>[...awgEngineServerSources]..sort(),
      );
    });

    test('reach the build context under src/', () async {
      final context = await registry.buildContextOf(DockerContainer.awg2);

      expect(context.keys, contains('src/device/receive.go'));
      expect(context['src/device/receive.go'], contains('Verqis'));
      expect(
        (await registry.buildContextOf(DockerContainer.awgAlt)).keys,
        context.keys,
      );
    });

    test('ride with no other container', () async {
      expect(await registry.buildContextOf(DockerContainer.wireGuard), isEmpty);
    });
  });

  group('the sources the post-quantum peer is built from', () {
    const registry = ScriptRegistry();

    test('are all of them, and nothing that is not one', () {
      final root = Directory(pqpskPeerRoot);
      final present = <String>[
        for (final entry in root.listSync(recursive: true))
          if (entry is File &&
              (entry.path.endsWith('.go') || entry.path.endsWith('go.mod')))
            if (!entry.path.endsWith('_test.go'))
              entry.path
                  .substring(root.path.length + 1)
                  .replaceAll(Platform.pathSeparator, '/'),
      ]..sort();

      expect(present, <String>[...pqpskPeerSources]..sort());
    });

    test('ride in the bundle, and their tests do not', () {
      expect(
        _bundledUnder(pqpskPeerRoot),
        <String>[...pqpskPeerSources]..sort(),
      );
    });

    test('carry the module file and the command', () async {
      final sources = await registry.pqpskPeer();

      expect(sources['go.mod'], contains('module verqis.local/pqpsk'));
      expect(sources['peer/main.go'], contains('package main'));
    });
  });

  group('the sources the port mapper is built from', () {
    const registry = ScriptRegistry();

    test('are all of them, and nothing that is not one', () {
      final root = Directory(portmapRoot);
      final present = <String>[
        for (final entry in root.listSync(recursive: true))
          if (entry is File &&
              (entry.path.endsWith('.go') || entry.path.endsWith('go.mod')))
            if (!entry.path.endsWith('_test.go'))
              entry.path
                  .substring(root.path.length + 1)
                  .replaceAll(Platform.pathSeparator, '/'),
      ]..sort();

      expect(present, <String>[...portmapSources]..sort());
    });

    test('ride in the bundle, and their tests do not', () {
      expect(_bundledUnder(portmapRoot), <String>[...portmapSources]..sort());
    });

    test('carry the module file and the command', () async {
      final sources = await registry.portmap();

      expect(sources['go.mod'], contains('module verqis.local/portmap'));
      expect(sources['daemon/main.go'], contains('package main'));
    });
  });
}

/// The assets `pubspec.yaml` declares under [root], relative to it. A folder
/// brings the files right in it, not those in its subfolders.
List<String> _bundledUnder(String root) => <String>[
  for (final line in File('pubspec.yaml').readAsLinesSync())
    if (line.trim() case final entry when entry.startsWith('- $root/'))
      if (entry.substring(2) case final path when path.endsWith('/'))
        for (final file in Directory(path).listSync().whereType<File>())
          file.path
              .substring('$root/'.length)
              .replaceAll(Platform.pathSeparator, '/')
      else
        entry.substring('- $root/'.length),
]..sort();
