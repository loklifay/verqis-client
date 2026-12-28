FROM debian:trixie
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      systemd systemd-sysv openssh-server sudo \
 && rm -rf /var/lib/apt/lists/* \
 && printf 'PasswordAuthentication yes\n' > /etc/ssh/sshd_config.d/50-cloudimg-settings.conf \
 && systemctl enable ssh
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
