import 'package:dartssh2/dartssh2.dart';

/// The `ssh` of Debian 13 at its current security update, openssh
/// 1:10.0p1-7+deb13u4: `version.h` there says 10.0p2 and `debian/rules`
/// appends the package revision.
const String openSshIdent = 'OpenSSH_10.0p2 Debian-7+deb13u4';

/// The KEXINIT of an OpenSSH 10 client with default options (`myproposal.h`,
/// `compression_alg_list(0)`), so its HASSH is a real client's. Host keys
/// leave out certificate and security-key types, which HASSH does not count.
const SSHAlgorithms openSshAlgorithms = SSHAlgorithms(
  kex: [
    SSHKexType.mlkem768x25519,
    SSHKexType.sntrup761x25519,
    SSHKexType.sntrup761x25519OpenSSH,
    SSHKexType.x25519Rfc,
    SSHKexType.x25519,
    SSHKexType.nistp256,
    SSHKexType.nistp384,
    SSHKexType.nistp521,
    SSHKexType.dhGexSha256,
    SSHKexType.dh16Sha512,
    SSHKexType.dh18Sha512,
    SSHKexType.dh14Sha256,
  ],
  hostkey: [
    SSHHostkeyType.ed25519,
    SSHHostkeyType.ecdsa256,
    SSHHostkeyType.ecdsa384,
    SSHHostkeyType.ecdsa521,
    SSHHostkeyType.rsaSha512,
    SSHHostkeyType.rsaSha256,
  ],
  cipher: [
    SSHCipherType.chacha20poly1305,
    SSHCipherType.aes128gcm,
    SSHCipherType.aes256gcm,
    SSHCipherType.aes128ctr,
    SSHCipherType.aes192ctr,
    SSHCipherType.aes256ctr,
  ],
  mac: [
    SSHMacType.umac64Etm,
    SSHMacType.umac128Etm,
    SSHMacType.hmacSha256Etm,
    SSHMacType.hmacSha512Etm,
    SSHMacType.hmacSha1Etm,
    SSHMacType.umac64,
    SSHMacType.umac128,
    SSHMacType.hmacSha256,
    SSHMacType.hmacSha512,
    SSHMacType.hmacSha1,
  ],
  // Never zlib: RFC 4253 requires `none` of every server.
  compression: ['none', 'zlib@openssh.com'],
  extInfoBeforeStrictKex: true,
);
