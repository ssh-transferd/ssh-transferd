ARG ALPINE_VERSION=3.24
FROM alpine:${ALPINE_VERSION}
LABEL org.opencontainers.image.title="ssh-transferd" \
      org.opencontainers.image.description="SFTP, modern SCP and rsync over SSH" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.version="0.1.2"
RUN apk upgrade --no-cache && apk add --no-cache \
    'openssh-server>=10.3_p1-r2' openssh-sftp-server openssh-keygen 'rsync>=3.5.2-r1' \
    && mkdir -p /opt/ssh-transferd/base /jails /run/sshd \
    && cp -p /etc/passwd /etc/group /etc/shadow /opt/ssh-transferd/base/
COPY scripts/ /usr/local/lib/ssh-transferd/
RUN chmod 0755 /usr/local/lib/ssh-transferd/*.sh \
    && /usr/local/lib/ssh-transferd/build-jail.sh /opt/ssh-transferd/jail \
    && chroot /opt/ssh-transferd/jail /usr/bin/rsync --version >/dev/null \
    && chroot /opt/ssh-transferd/jail /usr/lib/ssh/sftp-server -Q requests >/dev/null
EXPOSE 22
ENTRYPOINT ["/usr/local/lib/ssh-transferd/entrypoint.sh"]
