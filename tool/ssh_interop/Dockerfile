FROM alpine:3.24

RUN apk add --no-cache openssh-server openssh-sftp-server \
    && ssh-keygen -A \
    && for user in dartssh2 dartssh2-nopty; do \
        adduser -D -s /bin/sh "$user" \
        && echo "$user:dartssh2-test-password" | chpasswd || exit 1; \
    done

COPY sshd_config /etc/ssh/sshd_config

CMD ["/usr/sbin/sshd", "-D", "-e"]
