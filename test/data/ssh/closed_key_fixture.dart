/// A throwaway Ed25519 key from OpenSSH 10.3p1, closed with
/// `ssh-keygen -p -a 1 -N 'the passphrase'`: one bcrypt round costs a test nothing.
const String closedKey = r'''
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABAf6chfkn
zAd2J4G+pWxXROAAAAAQAAAAEAAAAzAAAAC3NzaC1lZDI1NTE5AAAAICgdD05sxbPgHTCm
6xcqtbuCBPxDxdY96uCywuXLhcEUAAAAkFwCCnrRPcy1o9Wwa/ijty3g9SsRCwAw/eusdg
+MLv02626rJCeVPhQiaC/udtwdibpkaBpWBoFPJihOPhTEfiqt4hxFMA9ZdlVqbxkEWSJq
+zeN4UYIl/Q9GioGAd/JS0S8n0sW2p+7e6uXzsxaMcStbB1M+ISCp1aUI5TZCKpCROEC23
U1e6sMRtgDF2VnkQ==
-----END OPENSSH PRIVATE KEY-----
''';

const String closedKeyPassphrase = 'the passphrase';

/// The public half `ssh-keygen` wrote beside it, without the type and comment.
const String closedKeyPublicBlob =
    'AAAAC3NzaC1lZDI1NTE5AAAAICgdD05sxbPgHTCm6xcqtbuCBPxDxdY96uCywuXLhcEU';
