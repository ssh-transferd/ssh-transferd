FROM alpine:3.24@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf
ARG VERSION=development
ARG REVISION=unknown
LABEL org.opencontainers.image.title="ssh-transferd OpenSSH and rsync client" \
      org.opencontainers.image.source="https://github.com/ssh-transferd/ssh-transferd" \
      org.opencontainers.image.version="$VERSION" \
      org.opencontainers.image.revision="$REVISION"
RUN apk upgrade --no-cache \
    && apk add --no-cache openssh-client-default openssh-keygen rsync su-exec \
    && mkdir -p /opt/openssh-client \
    && apk query --installed --fields name,version,license,origin,url --format json '*' \
       > /opt/openssh-client/packages.json \
    && { ssh -V; rsync --version; } > /opt/openssh-client/versions.txt 2>&1
COPY entrypoint.sh /opt/openssh-client/entrypoint.sh
RUN chmod 0755 /opt/openssh-client/entrypoint.sh
WORKDIR /work
ENTRYPOINT ["/opt/openssh-client/entrypoint.sh"]
CMD ["sh"]
