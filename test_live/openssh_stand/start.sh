set -e
echo 'root:verqis-live' | chpasswd
ssh-keygen -A >/dev/null
start() {
  port=$1; shift
  {
    printf 'PermitRootLogin yes\nPasswordAuthentication yes\nUsePAM no\n'
    printf 'LogLevel DEBUG1\nSubsystem sftp internal-sftp\nPort %s\n' "$port"
    for line in "$@"; do printf '%s\n' "$line"; done
  } > /etc/ssh/sshd_$port.conf
  /usr/sbin/sshd -f /etc/ssh/sshd_$port.conf -E /var/log/sshd_$port.log
}
if [ "$STAND" = noble ]; then
  start 2220
else
  start 2201
  start 2202 'KexAlgorithms mlkem768x25519-sha256'
  start 2203 'KexAlgorithms sntrup761x25519-sha512'
  start 2204 'KexAlgorithms sntrup761x25519-sha512@openssh.com'
  start 2205 'KexAlgorithms diffie-hellman-group16-sha512'
  start 2206 'KexAlgorithms diffie-hellman-group18-sha512'
  start 2207 'Ciphers aes128-ctr' 'MACs umac-64@openssh.com'
  start 2208 'Ciphers aes128-ctr' 'MACs umac-128@openssh.com'
  start 2209 'Ciphers aes256-ctr' 'MACs umac-64-etm@openssh.com'
  start 2210 'Ciphers aes192-ctr' 'MACs umac-128-etm@openssh.com'
  start 2211 'Ciphers aes128-ctr' 'MACs hmac-sha1-etm@openssh.com'
fi
exec sleep infinity
