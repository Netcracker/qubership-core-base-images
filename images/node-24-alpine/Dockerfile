ARG BASE_IMAGE

# Alpine 3.25+ repositories no longer ship Node.js 24, so take the musl build
# from the official Node.js image. Keep its Alpine suffix equal to (or older
# than) the core-alpine release so libstdc++ stays compatible.
FROM node:24.23.0-alpine3.25@sha256:c20202e30389495313c0525dea9595a486ff2b09dda6bdf40bf95706e2498a54 AS node

FROM ${BASE_IMAGE}

ARG BASE_IMAGE_TAG=node:24-alpine-unknown
ARG UID=10001
ARG GID=root

USER root

COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm

RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm && \
    ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx && \
    node --version && npm --version && \
    printf '%s\n' "$BASE_IMAGE_TAG" > /etc/base-image-release

ENV NODE_USE_SYSTEM_CA=1

USER ${UID}:${GID}
