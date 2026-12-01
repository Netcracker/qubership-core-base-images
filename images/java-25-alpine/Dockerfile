ARG BASE_IMAGE

FROM amazoncorretto:25-alpine-jdk@sha256:1124f698f69d2185828dbd1a1ebeb9aee21884ac64bed7af3deeafd20b21a9dc AS jlink
RUN apk --no-cache add binutils
RUN $JAVA_HOME/bin/jlink \
    --add-modules ALL-MODULE-PATH \
    --module-path $JAVA_HOME/jmods \
    --strip-debug \
    --no-man-pages \
    --no-header-files \
    --compress=zip-6 \
    --generate-cds-archive \
    --output /opt/jre

FROM ${BASE_IMAGE}
ARG TARGETOS
ARG TARGETARCH
ARG UID=10001
ARG GID=root
ARG BASE_IMAGE_TAG=java:25-alpine-unknown

LABEL maintainer="qubership"

USER root

RUN apk --no-cache add \
    p11-kit-trust

COPY --from=jlink /opt/jre /usr/lib/jvm/java-25-amazon-corretto

ENV JAVA_HOME=/usr/lib/jvm/java-25-amazon-corretto \
    MALLOC_ARENA_MAX=2 \
    MALLOC_MMAP_THRESHOLD_=131072 \
    MALLOC_TRIM_THRESHOLD_=131072 \
    MALLOC_TOP_PAD_=131072 \
    MALLOC_MMAP_MAX=65536 \
    JAVA_CERTIFICATE_FILE_LOCATION=/etc/ssl/certs/java/cacerts

# The trust store is filled in here and not only by the entrypoint, which never runs for a downstream
# `docker build`: build steps doing TLS (Quarkus augmentation, Keycloak's `kc.sh build`) read this file
# directly, and an empty keystore fails them with "problem accessing trust store"
#
# JAVA_HOME/lib/security/jssecacerts links to the keystore the entrypoint builds under /tmp/ca-trust when
# certificates are added at start. The JVM reads jssecacerts in place of cacerts when the file exists, so neither
# a JVM option nor a writable path outside /tmp is needed; without that keystore the link dangles and cacerts is read.
RUN ln -s ${JAVA_HOME}/bin/java /usr/bin/java && \
    ln -s ${JAVA_HOME}/bin/keytool /usr/bin/keytool && \
    chown -R ${UID}:${GID} ${JAVA_HOME}/lib/security/ && \
    mkdir -p $(dirname ${JAVA_CERTIFICATE_FILE_LOCATION}) && \
    rm -f ${JAVA_HOME}/lib/security/cacerts && \
    ln -s ${JAVA_CERTIFICATE_FILE_LOCATION} ${JAVA_HOME}/lib/security/cacerts && \
    ln -s /tmp/ca-trust/java-cacerts ${JAVA_HOME}/lib/security/jssecacerts && \
    trust extract --overwrite --format=java-cacerts --filter=ca-anchors --purpose server-auth ${JAVA_CERTIFICATE_FILE_LOCATION} && \
    mkdir -p /tmp/cert && \
    chmod -R ug+rw /tmp && \
    chown -R ${UID}:${GID} /tmp && \
    mkdir -p /etc/env && \
    chmod -R ug+rw /etc/env && \
    chown -R ${UID}:${GID} /etc/env && \
    chmod g=u /etc/passwd && \
    chmod ug+rw ${JAVA_CERTIFICATE_FILE_LOCATION} && \
    chown ${UID}:${GID} ${JAVA_CERTIFICATE_FILE_LOCATION} && \
    mkdir -p /etc/secret && \
    chmod ug+rw /etc/secret && \
    chown ${UID}:${GID} /etc/secret && \
    chmod ug+rx -R /usr/bin && \
    chown -R ${UID}:${GID} /usr/bin && \
    mkdir -p /run/lock/subsys && \
    chmod ug+rw /run/lock && \
    chown ${UID}:${GID} /run/lock && \
    chmod ug+rw /var/lock && \
    chown ${UID}:${GID} /var/lock && \
    chmod ug+rw /var/run && \
    chown ${UID}:${GID} /var/run && \
    chown -R ${UID}:${GID} /etc/ca-certificates.conf && \
    mkdir -p /app/volumes/certs && \
    find /etc/ssl/certs \( -type d -exec chmod ug+rw {} \; -exec chown ${UID}:${GID} {} \; -o -type f -exec chmod 644 {} \; -exec chown ${UID}:${GID} {} \; \) && \
    find /usr/local/share/ca-certificates/ \( -type d -exec chmod ug+rw {} \; -exec chown ${UID}:${GID} {} \; -o -type f -exec chmod 644 {} \; -exec chown ${UID}:${GID} {} \; \) && \
    find /usr/share/ca-certificates/ \( -type d -exec chmod ug+rw {} \; -exec chown ${UID}:${GID} {} \; -o -type f -exec chmod 644 {} \; -exec chown ${UID}:${GID} {} \; \) && \
    find /app \( -type d -exec chmod ug+rwx {} \; -exec chown ${UID}:${GID} {} \; -o -type f -exec chmod ug+rw {} \; -exec chown ${UID}:${GID} {} \; \)

RUN echo $BASE_IMAGE_TAG > /etc/base-image-release

# Set user appuser for image run and all the following RUN, CMD and ENTRYPOINT commands
USER ${UID}:${GID}
