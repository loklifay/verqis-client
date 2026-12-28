import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/install/console_guard.dart';

void main() {
  group('a line that cannot be taken back', () {
    const dangers = <String, ConsoleDanger>{
      'rm -rf /': ConsoleDanger.erasesData,
      'sudo rm -rf --no-preserve-root /': ConsoleDanger.erasesData,
      'rm -fr /opt/amnezia/awg': ConsoleDanger.erasesData,
      'cd /tmp && rm -r *': ConsoleDanger.erasesData,
      'sudo docker rm -f amnezia-awg': ConsoleDanger.erasesData,
      'docker system prune -a': ConsoleDanger.erasesData,
      'docker volume rm data': ConsoleDanger.erasesData,
      'mkfs.ext4 /dev/sdb1': ConsoleDanger.erasesData,
      'dd if=/dev/zero of=/dev/sda bs=1M': ConsoleDanger.erasesData,
      'echo x > /dev/sda': ConsoleDanger.erasesData,
      'chmod -R 777 /': ConsoleDanger.erasesData,
      'sudo systemctl stop ssh': ConsoleDanger.cutsAccess,
      'systemctl disable --now sshd.service': ConsoleDanger.cutsAccess,
      'service ssh stop': ConsoleDanger.cutsAccess,
      'iptables -F': ConsoleDanger.cutsAccess,
      'iptables -P INPUT DROP': ConsoleDanger.cutsAccess,
      'nft flush ruleset': ConsoleDanger.cutsAccess,
      'sudo ufw enable': ConsoleDanger.cutsAccess,
      'ufw default deny incoming': ConsoleDanger.cutsAccess,
      'ip link set eth0 down': ConsoleDanger.cutsAccess,
      'passwd': ConsoleDanger.cutsAccess,
      'rm ~/.ssh/authorized_keys': ConsoleDanger.cutsAccess,
      'echo key > ~/.ssh/authorized_keys': ConsoleDanger.cutsAccess,
      'pkill sshd': ConsoleDanger.cutsAccess,
      'reboot': ConsoleDanger.stopsMachine,
      'sudo shutdown -h now': ConsoleDanger.stopsMachine,
      '/sbin/poweroff': ConsoleDanger.stopsMachine,
      'systemctl reboot': ConsoleDanger.stopsMachine,
      'init 6': ConsoleDanger.stopsMachine,
      'apt update; reboot': ConsoleDanger.stopsMachine,
      ':(){ :|:& };:': ConsoleDanger.stopsMachine,
    };

    for (final MapEntry(key: command, value: danger) in dangers.entries) {
      test(command, () => expect(consoleDangerOf(command), danger));
    }
  });

  group('a line that is safe to send as it is', () {
    const safe = <String>[
      'ls -la /',
      'rm -rf /tmp/build',
      'rm -r ./cache',
      'rm file.txt',
      'sudo docker ps -a',
      'sudo docker restart amnezia-awg',
      'sudo docker logs --tail 200 amnezia-awg',
      'systemctl status ssh',
      'systemctl restart docker',
      'iptables -L -n',
      'ufw status',
      'ufw allow 2222/tcp',
      'echo reboot',
      'grep -r shutdown /etc',
      'ping -c 4 1.1.1.1',
      'df -h',
      'echo key >> ~/.ssh/authorized_keys',
      'journalctl -u docker -n 100 2>&1',
    ];

    for (final command in safe) {
      test(command, () => expect(consoleDangerOf(command), isNull));
    }
  });
}
