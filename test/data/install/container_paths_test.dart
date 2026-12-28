import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the AmneziaWG containers', () {
    test('the two generations share one directory', () {
      expect(
        containerDirectoryOf(DockerContainer.awg),
        containerDirectoryOf(DockerContainer.awg2),
      );
    });

    test('and are told apart by the config they write', () {
      expect(
        containerPathsOf(DockerContainer.awg2).config,
        endsWith('awg0.conf'),
      );
      expect(
        containerPathsOf(DockerContainer.awg).config,
        endsWith('wg0.conf'),
      );
    });
  });

  group('the second entrance', () {
    test('shares no path at all with the first', () {
      final first = containerPathsOf(DockerContainer.awg2);
      final second = containerPathsOf(DockerContainer.awgAlt);

      expect(second.config, isNot(first.config));
      expect(second.publicKey, isNot(first.publicKey));
      expect(second.sharedPresharedKey, isNot(first.sharedPresharedKey));
      expect(second.interface, isNot(first.interface));
      expect(
        containerDirectoryOf(DockerContainer.awgAlt),
        isNot(containerDirectoryOf(DockerContainer.awg2)),
      );
    });

    test('keeps every path under its own directory', () {
      final paths = containerPathsOf(DockerContainer.awgAlt);

      for (final path in [
        paths.config,
        paths.publicKey,
        paths.sharedPresharedKey,
      ]) {
        expect(path, startsWith('$secondEntranceDirectory/'));
      }
    });

    test('is driven by the same binary as the current container', () {
      expect(
        containerPathsOf(DockerContainer.awgAlt).binary,
        containerPathsOf(DockerContainer.awg2).binary,
      );
    });

    test('names its interface after its config', () {
      final paths = containerPathsOf(DockerContainer.awgAlt);

      expect(paths.interface, secondEntranceInterface);
      expect(paths.config, endsWith('/${paths.interface}.conf'));
    });

    test('is not the name upstream will take for its next generation', () {
      expect(DockerContainer.awgAlt.wireName, isNot('amnezia-awg3'));
      expect(
        DockerContainer.fromWireName('verqis-awg-alt'),
        DockerContainer.awgAlt,
      );
    });
  });
}
