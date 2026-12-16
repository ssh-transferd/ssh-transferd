ARG TRANSFER_CLIENT=ssh-transferd-openssh-client:local
FROM docker:27.5.1-cli@sha256:851f91d241214e7c6db86513b270d58776379aacc5eb9c4a87e5b47115e3065c AS dockercli
FROM ${TRANSFER_CLIENT}
COPY packages.lock /opt/acceptance-client/packages.lock
# Every installed APK, including transitive dependencies, is version-locked.
RUN set -- $(cat /opt/acceptance-client/packages.lock) \
    && apk add --no-cache "$@" \
    && apk query --installed --fields name,version --format json '*' \
       | jq -r '.[] | .name+"="+.version' | sort > /tmp/installed.lock \
    && diff -u /opt/acceptance-client/packages.lock /tmp/installed.lock \
    && apk query --installed --fields name,version --format default '*' \
       | awk '/^Name: / {name=$2} /^Version: / {print name "=" $2}' | sort > /tmp/common.lock \
    && while IFS= read -r package; do grep -Fx "$package" /tmp/common.lock >/dev/null || exit 1; done < /opt/openssh-client/packages.lock \
    && rm /tmp/common.lock \
    && rm /tmp/installed.lock
COPY --from=dockercli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=dockercli /usr/local/libexec/docker/cli-plugins/docker-buildx /usr/local/libexec/docker/cli-plugins/docker-buildx
RUN mv /usr/bin/ssh /usr/bin/ssh-client
COPY ssh /usr/bin/ssh
COPY entrypoint.sh /opt/acceptance-client/entrypoint.sh
RUN chmod 0755 /usr/bin/ssh /opt/acceptance-client/entrypoint.sh \
    && { perl -v; rsync --version; ssh-client -V; openssl version; docker --version; docker buildx version; } \
       > /opt/acceptance-client/versions.txt 2>&1
ENTRYPOINT ["/opt/acceptance-client/entrypoint.sh"]
