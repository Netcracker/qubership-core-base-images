# despite this argument user for runtime docker part, docker buildx failed to builde image if move
# this declaration anywhere else
ARG BASE_IMAGE

FROM alpine:3.25@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc AS builder

RUN apk add --no-cache \
    build-base linux-headers \
    cmake pkgconfig \
    git ca-certificates patch \
    curl-dev pcre-dev zlib-dev protobuf-dev \
    c-ares-dev re2-dev libstdc++ luajit-dev \
    grpc-dev abseil-cpp-dev

WORKDIR /usr/src

# renovate: datasource=github-tags depName=nginx/nginx
ARG NGINX_VERSION=release-1.31.10
# renovate: datasource=github-tags depName=vision5/ngx_devel_kit
ARG NGX_DEVEL_KIT_VERSION=v0.3.4
# lua-nginx-module and lua-resty-core must be updated together: lua-resty-core pins an exact
# ngx_lua version (e.g. v0.1.34rc3 requires v0.10.31) and nginx fails to init Lua otherwise
# renovate: datasource=github-tags depName=openresty/lua-nginx-module
ARG LUA_NGINX_MODULE_VERSION=v0.10.31
# renovate: datasource=git-refs depName=https://github.com/google/ngx_brotli.git currentValue=master
ARG NGX_BROTLI_COMMIT=53e0fb55f250f48fe80c0ddbf6c0f7103cdbaae1
# renovate: datasource=github-tags depName=openresty/headers-more-nginx-module
ARG HEADERS_MORE_VERSION=v0.42
# renovate: datasource=github-tags depName=openresty/lua-resty-lrucache
ARG LUA_RESTY_LRUCACHE_VERSION=v0.15
# renovate: datasource=github-tags depName=openresty/lua-resty-core
ARG LUA_RESTY_CORE_VERSION=v0.1.34rc3
# renovate: datasource=git-refs depName=https://github.com/nginxinc/nginx-otel.git currentValue=main
ARG NGINX_OTEL_COMMIT=e3b6c98b1556e4c82cec39acc7be91a62449fa84
# renovate: datasource=github-tags depName=knyar/nginx-lua-prometheus
ARG NGINX_LUA_PROMETHEUS_VERSION=0.20260912

RUN git clone --depth 1 --branch ${NGINX_VERSION} https://github.com/nginx/nginx.git && \
    git clone --depth 1 --branch ${NGX_DEVEL_KIT_VERSION} https://github.com/vision5/ngx_devel_kit.git && \
    git clone --depth 1 --branch ${LUA_NGINX_MODULE_VERSION} https://github.com/openresty/lua-nginx-module.git && \
    git clone --depth 1 --recurse-submodules --shallow-submodules --revision ${NGX_BROTLI_COMMIT} https://github.com/google/ngx_brotli.git && \
    git clone --depth 1 --branch ${HEADERS_MORE_VERSION} https://github.com/openresty/headers-more-nginx-module.git

# OpenResty delayed posted events patch: without it lua-nginx-module logs
# "ngx.sleep(0) called without delayed events patch" WARN on every ngx.sleep(0),
# which nginx-lua-prometheus calls on every /prometheus scrape
COPY images/nginx-alpine/patches/nginx-delayed_posted_events.patch /usr/src/
RUN cd nginx && patch -p1 --forward < /usr/src/nginx-delayed_posted_events.patch && \
    grep -q HAVE_POSTED_DELAYED_EVENTS_PATCH src/event/ngx_event_posted.h

RUN cd ngx_brotli/deps/brotli && mkdir -p out && cd out && \
    cmake -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_INSTALL_PREFIX=./installed .. && \
    cmake --build . -j$(nproc) --config Release --target brotlienc

RUN CONFIG="\
        --prefix=/etc/nginx \
        --sbin-path=/usr/sbin/nginx \
        --modules-path=/usr/lib/nginx/modules \
        --conf-path=/etc/nginx/nginx.conf \
        --error-log-path=/var/log/nginx/error.log \
        --http-log-path=/var/log/nginx/access.log \
        --pid-path=/var/run/nginx.pid \
        --lock-path=/var/run/nginx.lock \
        --http-client-body-temp-path=/var/cache/nginx/client_temp \
        --http-proxy-temp-path=/var/cache/nginx/proxy_temp \
        --http-fastcgi-temp-path=/var/cache/nginx/fastcgi_temp \
        --http-uwsgi-temp-path=/var/cache/nginx/uwsgi_temp \
        --http-scgi-temp-path=/var/cache/nginx/scgi_temp \
        --user=appuser \
        --with-http_gunzip_module \
        --with-http_gzip_static_module \
        --with-http_v2_module \
        --with-http_ssl_module \
        --with-ipv6 \
        --with-ld-opt="-Wl,-rpath,/usr/lib" \
        --with-http_auth_request_module \
        --with-http_sub_module \
        --with-http_stub_status_module \
        --with-compat \
        --add-module=/usr/src/ngx_devel_kit \
        --add-module=/usr/src/lua-nginx-module \
        --add-dynamic-module=/usr/src/ngx_brotli \
        --add-module=/usr/src/headers-more-nginx-module \
    " && \
    export LUAJIT_LIB=/usr/lib && \
    export LUAJIT_INC=/usr/include/luajit-2.1 && \
    cd nginx/ && auto/configure $CONFIG

RUN cd nginx/ && make -j$(nproc) && make install

RUN git clone https://github.com/nginxinc/nginx-otel.git && \
    cd nginx-otel && \
    git checkout ${NGINX_OTEL_COMMIT} && \
    mkdir build && cd build && \
    cmake -DNGX_OTEL_NGINX_BUILD_DIR=/usr/src/nginx/objs \
      -DNGX_OTEL_GRPC=package \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_CXX_FLAGS="-D_LARGEFILE64_SOURCE -Wno-attributes -Wno-trigraphs -Wno-deprecated-declarations -Wno-return-type" \
      .. && \
    make -j$(nproc)

RUN mkdir -p lua && \
    git clone --depth 1 --branch ${LUA_RESTY_LRUCACHE_VERSION} https://github.com/openresty/lua-resty-lrucache.git /tmp/lua-cache/ && \
    cp -fR /tmp/lua-cache/* lua/ && \
    git clone --depth 1 --branch ${LUA_RESTY_CORE_VERSION} https://github.com/openresty/lua-resty-core.git /tmp/lua-core/ && \
    cp -fR /tmp/lua-core/* lua/ && \
    find lua/ -maxdepth 1 -mindepth 1 ! -name 'lib' -exec rm -rf -- {} +

# nginx-lua-prometheus: installed to the same location as in the legacy docker-nginx-base image
# (/usr/local/lib/lua/nginx-lua-prometheus) to keep existing lua_package_path settings working
RUN git clone --depth 1 --branch ${NGINX_LUA_PROMETHEUS_VERSION} https://github.com/knyar/nginx-lua-prometheus.git /tmp/lua-prometheus/ && \
    mkdir -p lua-prometheus && \
    cp /tmp/lua-prometheus/prometheus.lua \
       /tmp/lua-prometheus/prometheus_keys.lua \
       /tmp/lua-prometheus/prometheus_resty_counter.lua \
       lua-prometheus/

# ---- Runtime stage ----
FROM ${BASE_IMAGE}
LABEL maintainer="qubership"

ARG BASE_IMAGE_TAG=qubership-nginx-base:unknown
ARG UID=appuser
ARG GID=root

ENV LUA_LIB_ROOT=/usr/local/lib/lua
ENV LUA_PATH="$LUA_LIB_ROOT/?.lua;$LUA_LIB_ROOT/nginx-lua-prometheus/?.lua;;"

# switch to root for build phase
USER root
RUN echo $BASE_IMAGE_TAG > /etc/base-image-release

COPY --from=builder /usr/sbin/nginx /usr/sbin/nginx
COPY --from=builder /etc/nginx/ /etc/nginx/
COPY --from=builder /usr/lib/nginx/modules/ /usr/lib/nginx/modules/
COPY --from=builder /usr/local/bin/ /usr/local/bin/
COPY --from=builder /usr/local/share/luajit* /usr/local/share/
COPY --from=builder /usr/src/lua/lib/ /usr/local/lib/lua/
COPY --from=builder /usr/src/lua-prometheus/ /usr/local/lib/lua/nginx-lua-prometheus/
COPY --from=builder /usr/local/lib/libopentelemetry_proto*.so /usr/local/lib/
COPY --from=builder \
    /usr/lib/libabsl_*.so* \
    /usr/lib/libupb_*.so* \
    /usr/lib/libgrpc*.so* \
    /usr/lib/libgpr.so* \
    /usr/lib/libprotobuf.so* \
    /usr/lib/libstdc*.so* \
    /usr/lib/libpcre.so* \
    /usr/lib/libssl.so* \
    /usr/lib/libcrypto.so* \
    /usr/lib/libz.so* \
    /usr/lib/libgcc_s.so* \
    /usr/lib/libre2.so* \
    /usr/lib/libcares.so* \
    /usr/lib/libaddress_sorting.so* \
    /usr/lib/libutf8_validity.so* \
    /usr/lib/libutf8_range_lib.so* \
    /usr/lib/libicuuc.so* \
    /usr/lib/libicudata.so* \
    /usr/lib/libbrotli*.so* \
    /usr/lib/libluajit*.so* \
    /usr/lib/
COPY --from=builder \
    /usr/src/nginx-otel/build/ngx_otel_module.so \
    /usr/lib/nginx/modules/

RUN mkdir -p /usr/share/nginx/html \
    && chown ${UID}:${GID} /usr/share/nginx/html

COPY --from=builder --chown=${UID}:${GID} /etc/nginx/html/index.html /usr/share/nginx/html/index.html

RUN mkdir -p /etc/nginx/base-image-conf \
    && chown ${UID}:${GID} /etc/nginx/base-image-conf

COPY --chown=${UID}:${GID} images/nginx-alpine/base-image-conf/probes-locations.conf /etc/nginx/base-image-conf/probes-locations.conf
COPY --chown=${UID}:${GID} images/nginx-alpine/base-image-conf/management-server.conf /etc/nginx/base-image-conf/management-server.conf

RUN rm -rf /etc/nginx/modules \
    && ln -s /usr/lib/nginx/modules /etc/nginx/modules \
    && mkdir -p /var/log/nginx \
    && ln -sf /dev/stdout /var/log/nginx/access.log \
    && ln -sf /dev/stderr /var/log/nginx/error.log \
    && touch /run/nginx.pid \
    && chown ${UID}:${GID} /run /run/nginx.pid

VOLUME /var/log
VOLUME /var/cache/nginx/client_temp
VOLUME /var/cache/nginx/proxy_temp
VOLUME /var/cache/nginx/fastcgi_temp
VOLUME /var/cache/nginx/uwsgi_temp
VOLUME /var/cache/nginx/scgi_temp

USER ${UID}
