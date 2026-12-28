import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/text/ansi.dart';
import 'package:verqis_client/data/install/docker_output.dart';
import 'package:flutter_test/flutter_test.dart';

AnsiStyle? _markOf(String raw) {
  final runs = markDockerLine(readAnsiLine(raw).$1).runs;
  return runs.length == 1 ? runs.single.style : null;
}

void main() {
  group('install_docker.sh', () {
    test('a clean run reports nothing', () {
      expect(
        dockerInstallFailure(
          'Docker version 27.5.1\nLinux 6.8.0-51-generic\n',
          needsModernKernel: true,
        ),
        isNull,
      );
    });

    test('AmneziaWG needs a kernel newer than 4.14', () {
      expect(
        dockerInstallFailure('Linux 4.9.0\n', needsModernKernel: true),
        const ServerFailure(ServerFailureReason.kernelTooOld),
      );
      expect(
        dockerInstallFailure('Linux 4.9.0\n', needsModernKernel: false),
        isNull,
      );
    });

    test('a held lock is the package manager, not Docker', () {
      expect(
        dockerInstallFailure(
          'Could not get lock /var/lib/dpkg/lock-frontend\n',
          needsModernKernel: false,
        ),
        const SshFailure(SshFailureReason.packageManagerBusy),
      );
    });

    test('podman is not a runtime this client installs into', () {
      expect(
        dockerInstallFailure(
          'Container runtime is not supported\n',
          needsModernKernel: false,
        ),
        const ServerFailure(ServerFailureReason.unsupportedDistribution),
      );
    });

    test('a missing binary means Docker never arrived', () {
      expect(
        dockerInstallFailure(
          'sh: 1: docker: not found\n',
          needsModernKernel: false,
        ),
        const ServerFailure(ServerFailureReason.dockerMissing),
      );
    });

    test('a stopped service is told apart from a missing one', () {
      expect(
        dockerInstallFailure(
          'Container runtime service not running\n',
          needsModernKernel: false,
        ),
        const ServerFailure(ServerFailureReason.dockerNotRunning),
      );
    });
  });

  group('build_container.sh', () {
    test('cgroups v2 has its own answer', () {
      expect(
        containerBuildFailure("this image doesn't work on cgroups v2\n"),
        const ServerFailure(ServerFailureReason.dockerCgroups),
      );
    });

    test('the pull rate limit is not a broken build', () {
      expect(
        containerBuildFailure(
          'You have reached your pull rate limit. You may increase the limit\n',
        ),
        const ServerFailure(ServerFailureReason.dockerPullRateLimit),
      );
    });

    test('a region Docker Hub refuses is not a broken build', () {
      expect(
        containerBuildFailure(
          'Since Docker is a US company, we must comply with US export control '
          'regulations. In an effort to comply with these, we now block all IP '
          'addresses that are located in Cuba, Iran, North Korea, Republic of '
          'Crimea, Sudan, and Syria.\n',
        ),
        const ServerFailure(ServerFailureReason.dockerRegionBlocked),
      );
    });

    test('a failed build says so', () {
      expect(
        containerBuildFailure('The command returned a non-zero code: 100\n'),
        const ServerFailure(ServerFailureReason.dockerFailed),
      );
    });

    // Seen on Ubuntu 26.04 with podman-docker.
    test('a build podman refused says so too', () {
      expect(
        containerBuildFailure(
          'STEP 1/10: FROM amneziavpn/amneziawg-go:latest\n'
          'Error: creating build container: short-name '
          '"amneziavpn/amneziawg-go:latest" did not resolve to an alias\n',
        ),
        const ServerFailure(ServerFailureReason.dockerFailed),
      );
      expect(
        containerBuildFailure(
          'Error: building at STEP "RUN apk add bash": while running '
          'runtime: exit status 1\n',
        ),
        const ServerFailure(ServerFailureReason.dockerFailed),
      );
    });

    test('a normal build log is not a failure', () {
      expect(
        containerBuildFailure('Successfully tagged amnezia-awg2:latest\n'),
        isNull,
      );
    });
  });

  group('run_container.sh', () {
    test('a taken port surfaces as a port failure, not a Docker one', () {
      expect(
        containerRunFailure(
          'docker: Error response from daemon: driver failed programming '
          'external connectivity on endpoint amnezia-awg2: Error starting '
          'userland proxy: listen udp4 0.0.0.0:55424: bind: address already '
          'in use.\n',
        ),
        const ServerFailure(ServerFailureReason.portInUse),
      );
    });

    test('a taken name is told from a taken port', () {
      expect(
        containerRunFailure(
          'docker: Error response from daemon: Conflict. The container name '
          '"/amnezia-awg2" is already in use by container "0f3ac1e9". You '
          'have to remove (or rename) that container to be able to reuse '
          'that name.\n',
        ),
        const ServerFailure(ServerFailureReason.containerNameTaken),
      );
    });

    test('a missing image is a Docker failure', () {
      expect(
        containerRunFailure('Unable to find image amnezia-awg2\n'),
        const ServerFailure(ServerFailureReason.dockerFailed),
      );
    });
  });

  group('configure_container.sh', () {
    test('the daemon reporting a missing container is believed', () {
      expect(
        containerMissingFailure(
          'Error response from daemon: No such container: amnezia-awg2\n',
          'amnezia-awg2',
        ),
        const ServerFailure(ServerFailureReason.containerMissing),
      );
    });

    test(
      'a long log that happens to say "is not running" is not a verdict',
      () {
        final noise = 'Error response from daemon: is not running${'.' * 700}';

        expect(containerMissingFailure(noise, 'amnezia-awg2'), isNull);
      },
    );

    test('ordinary output means the container answered', () {
      expect(containerMissingFailure('done\n', 'amnezia-awg2'), isNull);
    });

    test('a script that refused says so on a line of its own', () {
      expect(
        containerScriptError(
          '[!] WARNING: proxy-secret download failed or empty\n'
          '  [!] ERROR: TPROXY_HOSTNAME and TPROXY_ACME_EMAIL are required\n',
        ),
        '[!] ERROR: TPROXY_HOSTNAME and TPROXY_ACME_EMAIL are required',
      );
      expect(
        containerScriptError('[!] WARNING: /data/config.json missing\n'),
        isNull,
      );
    });

    test('an XRay key pair that could not be made is a refusal', () {
      expect(
        containerScriptError('verqis_xray_keygen=failed\n'),
        'verqis_xray_keygen=failed',
      );
    });
  });

  group('what goes in the log when Docker refuses', () {
    test('only the end of it', () {
      final output = [for (var step = 0; step < 50; step++) 'Step $step'];

      expect(dockerFailureTail(output.join('\n'), lines: 3), [
        'Step 47',
        'Step 48',
        'Step 49',
      ]);
    });

    test('a short output goes whole', () {
      expect(dockerFailureTail('one\ntwo\n'), ['one', 'two']);
    });

    test('progress rewritten in place is read as it was left', () {
      const progress =
          'fetch alpine\rfetch alpine 40%\rERROR: unable to select';

      expect(dockerFailureTail(progress), ['ERROR: unable to select']);
    });

    test('blank lines are not the answer to why it stopped', () {
      expect(dockerFailureTail('\n  \n\nfailed to solve\n\n'), [
        'failed to solve',
      ]);
    });

    test('an output with nothing in it says nothing', () {
      expect(dockerFailureTail('   \n\n'), isEmpty);
    });
  });
  group('the lines of a build, marked by what they say', () {
    const step = AnsiStyle(color: AnsiColor.blue, bold: true);
    const failure = AnsiStyle(color: AnsiColor.red);

    test('a step of every builder stands out', () {
      expect(
        [
          'Step 2/9 : RUN apk add wireguard-tools',
          'STEP 2/9: RUN apk add wireguard-tools',
          '#6 [2/4] RUN apk add wireguard-tools',
        ].map(_markOf),
        [step, step, step],
      );
    });

    test('a failure is red', () {
      expect(
        [
          'ERROR: failed to solve: process did not complete',
          '#6 ERROR: process "/bin/sh -c apk add" did not complete',
          'Error: building at STEP "RUN apk add"',
          'E: Unable to locate package docker-ce',
          "The command '/bin/sh -c apk add' returned a non-zero code: 1",
        ].map(_markOf),
        [failure, failure, failure, failure, failure],
      );
    });

    test('the rest is left as it came', () {
      expect(
        [
          ' ---> Running in 4f1c2a',
          '#6 DONE 3.2s',
          '#2 [internal] load .dockerignore',
          'go: downloading golang.org/x/net v0.62.0',
        ].map(_markOf),
        [AnsiStyle.plain, AnsiStyle.plain, AnsiStyle.plain, AnsiStyle.plain],
      );
    });

    test('a colour the program chose is kept', () {
      expect(
        _markOf('\x1b[91mERROR: no space left'),
        const AnsiStyle(color: AnsiColor.red),
      );
      expect(
        _markOf('\x1b[32mStep 2/9 : RUN true'),
        const AnsiStyle(color: AnsiColor.green),
      );
    });
  });
}
