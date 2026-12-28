import 'dart:io';

import 'package:verqis_client/data/install/iptables_rules.dart';
import 'package:verqis_client/data/install/patches/tor_onion_patch.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:flutter_test/flutter_test.dart';

import '../posix_shell.dart';

void main() {
  group('taking a tagged rule out', () {
    /// `iptables -S` quotes the comment, so a rebuilt deletion never matches.
    test('is done by line number, not by rebuilding what -S printed', () {
      expect(dropTaggedHelper, contains('--line-numbers'));
      expect(dropTaggedHelper, isNot(contains('-S ')));
      expect(dropTaggedHelper, isNot(contains(r"sed 's/^-A /-D /'")));
    });

    test('matches the tag as text rather than as a pattern', () {
      expect(dropTaggedHelper, contains(r'index($0, tag)'));
    });

    test('is bounded, so an unreadable chain cannot spin', () {
      expect(dropTaggedHelper, contains(r'[ "$attempt" -lt 64 ]'));
    });

    test('takes what an older client tagged too, and no one else\'s', () async {
      final shell = posixShell();
      final sandbox = Directory.systemTemp.createTempSync('tagged');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      File('${sandbox.path}/scenario.sh').writeAsStringSync('''
mkdir -p bin
cat > rules <<'RULES'
PREROUTING /* amnezia-forward:amnezia-awg-alt:r1 */
PREROUTING /* verqis-forward:verqis-awg-alt:r1 */
PREROUTING /* verqis-forward:amnezia-awg2:r1 */
PREROUTING /* the owner's own */
FORWARD /* amnezia-forward:amnezia-awg-alt:r1 */
RULES
cat > bin/iptables <<'STUB'
#!/bin/sh
[ "\$1" = -t ] && shift 2
case "\$1" in
  -L) awk -v chain="\$2" '\$1 == chain { n++; print n, \$0 }' rules ;;
  -D) awk -v chain="\$2" -v at="\$3" '\$1 == chain { n++; if (n == at) next } { print }' rules > rules.new && mv rules.new rules ;;
esac
STUB
chmod +x bin/iptables
PATH="\$PWD/bin:\$PATH"
export PATH
$dropTaggedHelper
${dropTaggedRules('nat', 'PREROUTING', forwardingRuleTag, 'verqis-awg-alt')}
cat rules
''');

      final result = await Process.run(
        shell!,
        ['scenario.sh'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );

      expect(
        result.stdout,
        'PREROUTING /* verqis-forward:amnezia-awg2:r1 */\n'
        "PREROUTING /* the owner's own */\n"
        'FORWARD /* amnezia-forward:amnezia-awg-alt:r1 */\n',
        reason: '${result.stderr}',
      );
    }, skip: shellSkip(posixShell()));

    test('a rule an older client tagged counts as one of ours', () {
      expect(
        hasTaggedRule(
          '-A DOCKER-USER -m comment --comment "amnezia-rate:amnezia-xray:20"',
          'verqis-rate',
          'amnezia-xray',
        ),
        isTrue,
      );
      expect(
        hasTaggedRule(
          '-A DOCKER-USER -m comment --comment "amnezia-rate:amnezia-xray2:20"',
          'verqis-rate',
          'amnezia-xray',
        ),
        isFalse,
      );
    });

    test('the forwards of an older client are not read as foreign', () {
      expect(ownRuleTags, containsAll(['amnezia-forward', 'verqis-forward']));
    });
  });

  group('the ports a rule matches on', () {
    test('a single port is a range of one', () {
      expect(
        dportRangeOf('-A PREROUTING -p udp --dport 51820 -j ACCEPT'),
        const PortRange(51820, 51820),
      );
    });

    test('the colon form is read as both ends', () {
      expect(
        dportRangeOf('-A PREROUTING -p udp --dport 20000:20100 -j ACCEPT'),
        const PortRange(20000, 20100),
      );
    });

    test('a rule that names no port is no range', () {
      expect(dportRangeOf('-A PREROUTING -j DOCKER'), isNull);
    });
  });

  group('the address a publication points at', () {
    // podman publishes in netavark's own table rather than a Docker chain.
    test('is read off netavark where Docker has no chain', () async {
      final shell = posixShell();
      final sandbox = Directory.systemTemp.createTempSync('publication');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      File('${sandbox.path}/scenario.sh').writeAsStringSync('''
mkdir -p bin
printf '#!/bin/sh\\nexit 1\\n' > bin/iptables
printf '#!/bin/sh\\necho 10.89.9.9\\n' > bin/docker
cat > bin/nft <<'STUB'
#!/bin/sh
echo 'table inet netavark {'
echo '  chain nv_1_dnat {'
echo '    ip daddr 203.0.113.7 udp dport 518201 dnat ip to 10.89.0.9:518201'
echo '    ip daddr 203.0.113.7 udp dport 51820 dnat ip to 10.89.0.5:51820'
echo '  }'
echo '}'
STUB
chmod +x bin/iptables bin/docker bin/nft
PATH="\$PWD/bin:\$PATH"
export PATH
${containerAddressLookup('amnezia-awg2', publishedPort: 51820)}
echo "found=\$address"
''');

      final result = await Process.run(
        shell!,
        ['scenario.sh'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );

      expect(
        result.stdout,
        contains('found=10.89.0.5\n'),
        reason: '${result.stderr}',
      );
    }, skip: shellSkip(posixShell()));
  });

  group('wrapping a script for the shell', () {
    test('a quote inside it does not end the argument', () {
      expect(quoteForShell("echo 'hi'"), r"'echo '\''hi'\'''");
    });
  });

  group('a name as a lookup carries it', () {
    test('is every label after its length, and the root', () {
      expect(dnsNameHex('chatgpt.com'), '076368617467707403636f6d00');
      expect(dnsNameHex('onion'), TorOnionPatch.onionSuffixHex);
    });

    test('is matched in lower case, as the rule ignores case anyway', () {
      expect(dnsNameHex('ChatGPT.com'), dnsNameHex('chatgpt.com'));
    });
  });

  group('the second family', () {
    test('drops its rules with ip6tables under a name of its own', () {
      expect(dropTagged6Helper, contains('drop_tagged6()'));
      expect(dropTagged6Helper, isNot(contains('iptables -t')));
      expect(
        dropTaggedRules('nat', 'PREROUTING', 'x', 'c', secondFamily: true),
        startsWith('drop_tagged6 nat PREROUTING '),
      );
    });
  });
}
