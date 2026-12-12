ARG BASE_IMAGE
ARG PYTHON_VERSION=3.15.2

FROM ghcr.io/astral-sh/uv:0.13.15@sha256:9e1afff0fa28872489c48436636abdb8b81f1a7cb4ad2052e73cb28b834f0027 AS uv

FROM ${BASE_IMAGE} AS python-build

ARG PYTHON_VERSION

USER root

COPY --from=uv /uv /usr/local/bin/uv

# uv downloads a checksum-verified, relocatable python-build-standalone CPython
ENV UV_PYTHON_INSTALL_DIR=/opt/uv-python

RUN uv python install --no-bin "$PYTHON_VERSION" && \
    mv /opt/uv-python/cpython-"$PYTHON_VERSION"-linux-* /opt/python && \
    /opt/python/bin/python3 --version

FROM ${BASE_IMAGE}

ARG PYTHON_VERSION
ARG BASE_IMAGE_TAG=python:3.15-ubi-unknown
ARG UID=10001
ARG GID=root

USER root

RUN microdnf -y install --nodocs --setopt=install_weak_deps=0 \
      file-libs libgomp && \
    microdnf clean all && \
    install -d -m 0775 -o "$UID" -g "$GID" /opt/venv && \
    printf '%s\n' "$BASE_IMAGE_TAG" > /etc/base-image-release

COPY --from=python-build /opt/python /opt/python

ENV VIRTUAL_ENV=/opt/venv \
    PYTHON_VERSION=${PYTHON_VERSION}
ENV PATH="${VIRTUAL_ENV}/bin:/opt/python/bin:${PATH}" \
    PIP_CERT=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    REQUESTS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt \
    AWS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt

USER ${UID}:${GID}

RUN umask 002 && \
    python3 -m venv "$VIRTUAL_ENV" && \
    chmod -R g=u "$VIRTUAL_ENV"
