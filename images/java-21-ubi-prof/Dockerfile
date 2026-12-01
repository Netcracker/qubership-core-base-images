ARG BASE_IMAGE
FROM ${BASE_IMAGE}
ARG TARGETOS
ARG TARGETARCH
ARG UID=10001
ARG GID=root
ARG BASE_IMAGE_TAG=java-prof:21-ubi-unknown

LABEL maintainer="qubership"

USER root

RUN rpm --import https://yum.corretto.aws/corretto.key && \
    curl --fail-with-body -sSL -o /etc/yum.repos.d/corretto.repo https://yum.corretto.aws/corretto.repo && \
    microdnf -y install --nodocs --setopt=install_weak_deps=0 \
      java-21-amazon-corretto-devel \
      fontconfig \
      dejavu-sans-fonts && \
    microdnf clean all

ENV JAVA_HOME=/usr/lib/jvm/java-21-amazon-corretto \
    MALLOC_ARENA_MAX=2 \
    MALLOC_MMAP_THRESHOLD_=131072 \
    MALLOC_TRIM_THRESHOLD_=131072 \
    MALLOC_TOP_PAD_=131072 \
    MALLOC_MMAP_MAX=65536 \
    JAVA_CERTIFICATE_FILE_LOCATION=/etc/ssl/certs/java/cacerts \
    NC_DIAGNOSTIC_MODE=off

# The trust store is filled in here and not only by the entrypoint, which never runs for a downstream
# `docker build`: build steps doing TLS (Quarkus augmentation, Keycloak's `kc.sh build`) read this file
# directly, and an empty keystore fails them with "problem accessing trust store"
#
# JAVA_HOME/lib/security/jssecacerts links to the keystore the entrypoint builds under /tmp/ca-trust when
# certificates are added at start. The JVM reads jssecacerts in place of cacerts when the file exists, so neither
# a JVM option nor a writable path outside /tmp is needed; without that keystore the link dangles and cacerts is read.
RUN chown -R ${UID}:${GID} ${JAVA_HOME}/lib/security/ && \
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
    mkdir -p /app/volumes/certs && \
    find /etc/ssl/certs /usr/local/share/ca-certificates \
      \( -type d -exec chmod ug+rwx {} + -o -type f -exec chmod ug+rw {} + \) && \
    chown -R ${UID}:${GID} /etc/ssl/certs /usr/local/share/ca-certificates && \
    find /app \( -type d -exec chmod ug+rwx {} \; -exec chown ${UID}:${GID} {} \; -o -type f -exec chmod ug+rw {} \; -exec chown ${UID}:${GID} {} \; \)

RUN echo $BASE_IMAGE_TAG > /etc/base-image-release

# renovate: datasource=maven depName=qubership-profiler-installer packageName=org.qubership.profiler:qubership-profiler-installer versioning=maven
ARG QUBERSHIP_PROFILER_VERSION=4.0.10
ARG MAVEN_CENTRAL_URL=https://repo.maven.apache.org/maven2
# Supported values are: local, remote. Local artifact enables testing the dockerfile without publishing the profiler to Central.
ARG QUBERSHIP_PROFILER_ARTIFACT_SOURCE=remote

RUN --mount=type=bind,source=local-artifacts,target=/build/artifacts mkdir /app/diag && \
    cd /app/diag && \
    if [ "$QUBERSHIP_PROFILER_ARTIFACT_SOURCE" = "local" ]; then \
      cp "/build/artifacts/qubership-profiler-installer-$QUBERSHIP_PROFILER_VERSION.zip" .; \
      cp "/build/artifacts/qubership-profiler-diagtools-$QUBERSHIP_PROFILER_VERSION-$TARGETOS-$TARGETARCH.tar.gz" .; \
    elif [ "$QUBERSHIP_PROFILER_ARTIFACT_SOURCE" = "remote" ]; then \
      curl --fail-with-body -OL "$MAVEN_CENTRAL_URL/org/qubership/profiler/qubership-profiler-installer/$QUBERSHIP_PROFILER_VERSION/qubership-profiler-installer-$QUBERSHIP_PROFILER_VERSION.zip"; \
      curl --fail-with-body -OL "$MAVEN_CENTRAL_URL/org/qubership/profiler/qubership-profiler-diagtools/$QUBERSHIP_PROFILER_VERSION/qubership-profiler-diagtools-$QUBERSHIP_PROFILER_VERSION-$TARGETOS-$TARGETARCH.tar.gz"; \
    else \
      echo "Unsupported QUBERSHIP_PROFILER_ARTIFACT_SOURCE=$QUBERSHIP_PROFILER_ARTIFACT_SOURCE. Supported values are local, remote"; \
      exit 127; \
    fi && \
    unzip "qubership-profiler-installer-$QUBERSHIP_PROFILER_VERSION.zip" && \
    mv lib/qubership-profiler-agent.jar lib/agent.jar && \
    rm "qubership-profiler-installer-$QUBERSHIP_PROFILER_VERSION.zip" && \
    tar -xzf "qubership-profiler-diagtools-$QUBERSHIP_PROFILER_VERSION-$TARGETOS-$TARGETARCH.tar.gz" --strip-components=1 && \
    rm "qubership-profiler-diagtools-$QUBERSHIP_PROFILER_VERSION-$TARGETOS-$TARGETARCH.tar.gz" && \
    chown -R ${UID}:${GID} /app/diag && \
    mkdir /app/diag/dump && \
    chmod ug+rw -R /app/diag && \
    chown -R ${UID}:${GID} /app/diag

COPY images/java-21-ubi-prof/font-local.conf /etc/fonts/local.conf

VOLUME /etc/ssl/certs/java/

USER ${UID}:${GID}
