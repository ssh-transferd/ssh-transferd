ARG TRANSFER_CLIENT=ssh-transferd-openssh-client:local
FROM docker:27.5.1-cli@sha256:851f91d241214e7c6db86513b270d58776379aacc5eb9c4a87e5b47115e3065c AS dockercli
FROM ${TRANSFER_CLIENT}
RUN apk upgrade --no-cache \
    && apk add --no-cache perl perl-utils openssl socat jq git coreutils tar gzip ca-certificates \
    && mkdir -p /opt/acceptance-client \
    && apk query --installed --fields name,version,license,origin,url --format json '*' \
       > /opt/acceptance-client/packages.json
COPY --from=dockercli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=dockercli /usr/local/libexec/docker/cli-plugins/docker-buildx /usr/local/libexec/docker/cli-plugins/docker-buildx
RUN mv /usr/bin/ssh /usr/bin/ssh-client
COPY ssh /usr/bin/ssh
COPY entrypoint.sh /opt/acceptance-client/entrypoint.sh
RUN chmod 0755 /usr/bin/ssh /opt/acceptance-client/entrypoint.sh \
    && { perl -v; rsync --version; ssh-client -V; openssl version; docker --version; docker buildx version; } \
       > /opt/acceptance-client/versions.txt 2>&1
ENTRYPOINT ["/opt/acceptance-client/entrypoint.sh"]
