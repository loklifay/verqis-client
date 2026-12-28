import '../../core/errors.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../config/xray_settings.dart';
import '../ssh/ssh_session.dart';

/// The first release whose XHTTP server reads an uplink sent as OPTIONS
/// rather than answering it as a CORS preflight (Xray-core #7290).
const XrayCoreVersion _optionsUplinkSince = (26, 10, 31);

/// The first release that frames Google Drive as this device's core does
/// (Xray-core #7548). S3 is read across either way.
const XrayCoreVersion _googleDriveFramesSince = (26, 12, 22);

typedef XrayCoreVersion = (int, int, int);

/// Refuses settings the container's core would accept and then serve wrongly:
/// an older server takes an OPTIONS uplink and never reads its body.
Future<void> requireXrayCoreFor(
  SshSession session,
  DockerContainer container,
  Map<String, Object?> settings,
) async {
  if (!xrayUplinkIsOptions(settings)) return;
  await _requireSince(
    session,
    container,
    _optionsUplinkSince,
    ServerFailureReason.xrayCoreTooOldForUplinkMethod,
  );
}

/// Refuses a Google Drive entrance the container's core would never answer.
Future<void> requireGoogleDriveFrames(
  SshSession session,
  DockerContainer container,
  Map<String, Object?> settings,
) async {
  if (!xrayXdriveOn(settings) ||
      xrayXdriveGrant(settings) is! XrayGoogleDriveGrant) {
    return;
  }
  await _requireSince(
    session,
    container,
    _googleDriveFramesSince,
    ServerFailureReason.xrayCoreTooOldForGoogleDrive,
  );
}

Future<void> _requireSince(
  SshSession session,
  DockerContainer container,
  XrayCoreVersion since,
  ServerFailureReason refusal,
) async {
  final printed = await session.run(
    'sudo docker exec -i ${container.wireName} xray version',
  );
  final version = xrayCoreVersionOf(printed.stdout);
  if (version == null || _older(version, since)) throw ServerFailure(refusal);
}

/// `Xray 26.10.31 (Xray, Penetrates Everything.) ...`, the first line of
/// `xray version`.
XrayCoreVersion? xrayCoreVersionOf(String printed) {
  final match = RegExp(r'^Xray (\d+)\.(\d+)\.(\d+)\b')
      .firstMatch(printed.trimLeft());
  if (match == null) return null;
  return switch ([
    for (var group = 1; group <= 3; group++)
      int.tryParse(match.group(group) ?? ''),
  ]) {
    [final int year, final int month, final int day] => (year, month, day),
    _ => null,
  };
}

bool _older(XrayCoreVersion version, XrayCoreVersion than) =>
    _rank(version) < _rank(than);

int _rank(XrayCoreVersion version) =>
    (version.$1 * 100 + version.$2) * 100 + version.$3;
