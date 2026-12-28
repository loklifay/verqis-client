import '../../domain/protocol/vpn_protocol.dart';

/// `amnezia-awg` uses `wg0.conf` and `wg`, `amnezia-awg2` uses `awg0.conf` and
/// `awg`. The wrong pair writes peers into a file that does not exist.
typedef ContainerPaths = ({
  String config,
  String publicKey,

  /// The key the container's scripts make, which accesses issued before each
  /// got a key of their own still carry.
  String sharedPresharedKey,
  String binary,
  String interface,
});

/// Every path of the second entrance derives from this, otherwise the two
/// entrances could share a file.
const String secondEntranceDirectory = '/opt/amnezia/awg-alt';

/// Also the base name of its config: `awg-quick` names the interface after
/// the file.
const String secondEntranceInterface = 'awg1';

ContainerPaths containerPathsOf(DockerContainer container) =>
    switch (container) {
      DockerContainer.awg2 => (
        config: '/opt/amnezia/awg/awg0.conf',
        publicKey: '/opt/amnezia/awg/wireguard_server_public_key.key',
        sharedPresharedKey: '/opt/amnezia/awg/wireguard_psk.key',
        binary: 'awg',
        interface: 'awg0',
      ),
      DockerContainer.awgAlt => (
        config: '$secondEntranceDirectory/$secondEntranceInterface.conf',
        publicKey: '$secondEntranceDirectory/wireguard_server_public_key.key',
        sharedPresharedKey: '$secondEntranceDirectory/wireguard_psk.key',
        binary: 'awg',
        interface: secondEntranceInterface,
      ),
      DockerContainer.awg => (
        config: '/opt/amnezia/awg/wg0.conf',
        publicKey: '/opt/amnezia/awg/wireguard_server_public_key.key',
        sharedPresharedKey: '/opt/amnezia/awg/wireguard_psk.key',
        binary: 'wg',
        interface: 'wg0',
      ),
      DockerContainer.wireGuard => (
        config: '/opt/amnezia/wireguard/wg0.conf',
        publicKey: '/opt/amnezia/wireguard/wireguard_server_public_key.key',
        sharedPresharedKey: '/opt/amnezia/wireguard/wireguard_psk.key',
        binary: 'wg',
        interface: 'wg0',
      ),
      DockerContainer.ssXray ||
      DockerContainer.xray ||
      DockerContainer.ipsec ||
      DockerContainer.openVpn ||
      DockerContainer.local => throw ArgumentError.value(
        container.wireName,
        'container',
        'is not a WireGuard family container',
      ),
    };

/// The XRay config and the one-line files `configure_container.sh` leaves.
/// The post-quantum keys are made later, the first time they are asked for.
typedef XrayPaths = ({
  String config,
  String uuid,
  String publicKey,
  String privateKey,
  String shortId,
  String mldsa65Seed,
  String mldsa65Verify,
  String vlessDecryption,
  String vlessEncryption,
  String tlsCertificate,
  String tlsKey,
});

/// `amnezia-awg2` shares the directory of `amnezia-awg`, as only one runs at a
/// time. The second entrance runs beside a first one and has its own.
String containerDirectoryOf(DockerContainer container) => switch (container) {
  DockerContainer.awg || DockerContainer.awg2 => '/opt/amnezia/awg',
  DockerContainer.awgAlt => secondEntranceDirectory,
  DockerContainer.wireGuard => '/opt/amnezia/wireguard',
  DockerContainer.xray => '/opt/amnezia/xray',
  DockerContainer.ssXray => '/opt/amnezia/ssxray',
  DockerContainer.ipsec => '/opt/amnezia/ikev2',
  DockerContainer.openVpn => '/opt/amnezia/openvpn',
  DockerContainer.local => throw ArgumentError.value(
    container.wireName,
    'container',
    'is on no machine and has no directory',
  ),
};

const XrayPaths xrayContainerPaths = (
  config: '/opt/amnezia/xray/server.json',
  uuid: '/opt/amnezia/xray/xray_uuid.key',
  publicKey: '/opt/amnezia/xray/xray_public.key',
  privateKey: '/opt/amnezia/xray/xray_private.key',
  shortId: '/opt/amnezia/xray/xray_short_id.key',
  mldsa65Seed: '/opt/amnezia/xray/xray_mldsa65_seed.key',
  mldsa65Verify: '/opt/amnezia/xray/xray_mldsa65_verify.key',
  vlessDecryption: '/opt/amnezia/xray/xray_vless_decryption.key',
  vlessEncryption: '/opt/amnezia/xray/xray_vless_encryption.key',
  tlsCertificate: '/opt/amnezia/xray/tls_cert.pem',
  tlsKey: '/opt/amnezia/xray/tls_key.pem',
);
