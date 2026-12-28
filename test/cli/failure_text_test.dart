import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/failure_text.dart';
import 'package:verqis_client/cli/l10n/cli_strings.g.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';

void main() {
  final strings = CliStrings.of('en');

  test('a split tunnel that failed is told from a driver that would not '
      'install', () {
    expect(
      describeFailure(
        strings,
        const TunnelFailure(TunnelFailureReason.splitTunnelFailed),
      ),
      strings.failureTunnelSplitFailed,
    );
    expect(
      describeFailure(
        strings,
        const TunnelFailure(TunnelFailureReason.splitDriverFailed),
      ),
      strings.failureTunnelDriverFailed,
    );
  });

  test('a copy an update left behind is not called an outdated service', () {
    expect(
      describeFailure(
        strings,
        const TunnelFailure(TunnelFailureReason.applicationOutdated),
      ),
      strings.failureTunnelApplicationOutdated,
    );
    expect(
      describeFailure(
        strings,
        const TunnelFailure(TunnelFailureReason.serviceOutdated),
      ),
      strings.failureTunnelServiceOutdated,
    );
  });

  test('a container that is not up is named, whichever way it is gone', () {
    expect(
      describeFailure(
        strings,
        const ServerFailure(ServerFailureReason.containerStopped),
      ),
      strings.failureServerContainerStopped,
    );
    expect(
      describeFailure(
        strings,
        const ServerFailure(ServerFailureReason.containerReplaced),
      ),
      strings.failureServerContainerReplaced,
    );
  });

  test('an unsupported protocol is named when the import knows it', () {
    expect(
      describeFailure(
        strings,
        const ConfigFailure(
          ConfigFailureReason.unsupportedProtocol,
          detail: 'tuic',
        ),
      ),
      strings.failureConfigUnsupportedProtocolNamed(name: 'tuic'),
    );
  });

  test('every reason a session ends for has a sentence', () {
    for (final reason in const [
      'adapter_failed',
      'adapter_blocked',
      'adapter_service_off',
      'handshake_timeout',
      'server_unresolved',
      'split_tunnel_failed',
      'routing_conflict',
      'port_unavailable',
      'invalid_config',
    ]) {
      expect(
        describeFailure(strings, failureOfReason(reason)),
        isNotNull,
        reason: reason,
      );
    }
  });

  test('a failure with no sentence is left to the caller', () {
    expect(
      describeFailure(strings, const SshFailure(SshFailureReason.timeout)),
      isNull,
    );
  });
}
