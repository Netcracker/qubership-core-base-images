# Qubership Base Images

This repository contains secure and feature-rich base images for containerized applications, designed with security and flexibility in mind. Images come in Alpine Linux and Red Hat UBI (Universal Base Image) flavours.

## Tag Naming

**Note**: `qubership-core-base` and `qubership-nginx-base` were previously published without an OS marker in the tag (e.g. `latest`, `1.2.3`). They have been renamed to carry an explicit `alpine-` prefix (`alpine-latest`, `alpine-1.2.3`), mirroring the `ubi-` prefix already used for the Red Hat UBI flavour and the `alpine-`/`ubi-` prefixes already used by the Java images. The old unprefixed tags are still published for backward compatibility.

**Proposal**: we'd like to make tagging fully OS-dependent going forward — every image tag explicitly carrying `alpine-` or `ubi-` — and retire the unprefixed `latest`/`<version>` tags for `qubership-core-base` and `qubership-nginx-base` in a future release. Consumers still relying on the unprefixed tags should migrate to the `alpine-` equivalents.

## Available Images

### 1. Base Alpine Image

A minimal Alpine-based image with essential security and system utilities: `qubership-core-base:alpine-xxx`.

### 2. Java Alpine Images

There are three Java images based on Alpine:
* Java 21 with JDK and profiler: `qubership-java-base:21-alpine-xxx`
* Java 25 with JRE: `qubership-java-base:25-alpine-xxx`
* Java 25 with JRE and profiler: `qubership-java-base-prof:25-alpine-xxx`
* Java 25 with JRE, maven, rclone for ATP: `qubership-java-base-atp:25-alpine-xxx`

### 3. Nginx Alpine Image

An Alpine-based NGINX image with Lua, Brotli compression, OpenTelemetry instrumentation, and common modules (HTTP/2, SSL, auth_request, sub filter, stub status, headers-more). Built on the core base image for consistent security and runtime behavior: `qubership-nginx-base:alpine-xxx`.

### 4. Base UBI Image

A minimal Red Hat UBI based image with the same security settings, entrypoint and runtime contract as the Alpine core image: `qubership-core-base:ubi-xxx`.

### 5. Java UBI Images

There are three Java images based on Red Hat UBI:
* Java 21 with JDK and profiler: `qubership-java-base:21-ubi-xxx`
* Java 25 with JRE: `qubership-java-base:25-ubi-xxx`
* Java 25 with JRE and profiler: `qubership-java-base-prof:25-ubi-xxx`

### 6. Python UBI Images

Python 3.14 and 3.15 images inherit the Qubership UBI core image from the same release. Python 3.14 comes from Red Hat RPMs. Python 3.15 is a checksum-verified [python-build-standalone](https://github.com/astral-sh/python-build-standalone) CPython installed with [uv](https://docs.astral.sh/uv/) in a build stage; uv itself is not shipped in the image. Release tags use `<python-series>-ubi-<version>` and `<python-series>-ubi-latest`. Snapshot tags use a hyphen between the Python major and minor versions, as in `3-14-ubi-main-snapshot`.

### 7. Node.js Alpine Images

[Node.js 24](images/node-24-alpine/Dockerfile) and [Node.js 26](images/node-26-alpine/Dockerfile) each have an Alpine image with npm built on the Qubership Alpine core image from the same release. Builds install `nodejs~24` or `nodejs-current~26` with npm from the core image's Alpine repositories. Releases use `qubership-nodejs-base:24-alpine-<version>` and `qubership-nodejs-base:26-alpine-<version>` on GHCR.

## Usage

### Base Alpine Image

```dockerfile
FROM ghcr.io/netcracker/qubership-core-base:alpine-latest
```
**Note**: Also published as `qubership-core-base:latest` (without the `alpine-` prefix) for backward compatibility.
**Note**: There is obsolete image labels named `qubership/core-base:latest`. Please, do not use it!

### Java Alpine Images

**Java 21 (JDK with profiler):**
```dockerfile
FROM ghcr.io/netcracker/qubership-java-base:21-alpine-latest
```

**Java 25 (JRE only):**
```dockerfile
FROM ghcr.io/netcracker/qubership-java-base:25-alpine-latest
```

**Java 25 (JRE with profiler):**
```dockerfile
FROM ghcr.io/netcracker/qubership-java-base-prof:25-alpine-latest
```

**Java 25 (JRE for ATP):**
```dockerfile
FROM ghcr.io/netcracker/qubership-java-base-atp:25-alpine-latest
```

**Note**: There are obsolete image labels named `qubership/java-base:latest`. Please, do not use them!
**Note**: Each [GitHub release](https://github.com/Netcracker/qubership-core-base-images/releases) lists the images it published, with their tags, in a "Docker Images" section.
**Note**: Images are available on GitHub Container Registry (`ghcr.io/netcracker/qubership/`) and support multi-platform builds (linux/amd64, linux/arm64). Use platform-specific tags if needed.

### Nginx Alpine Image

```dockerfile
FROM ghcr.io/netcracker/qubership-nginx-base:alpine-latest
```

**Note**: The Nginx image is published as `ghcr.io/netcracker/qubership-nginx-base` and supports multi-platform builds (linux/amd64, linux/arm64). Also published as `qubership-nginx-base:latest` (without the `alpine-` prefix) for backward compatibility.

### Base UBI Image

```dockerfile
FROM ghcr.io/netcracker/qubership-core-base:ubi-latest
```

### Java UBI Images

**Java 21 (JDK with profiler):**
```dockerfile
FROM ghcr.io/netcracker/qubership-java-base:21-ubi-latest
```

**Java 25 (JRE only):**
```dockerfile
FROM ghcr.io/netcracker/qubership-java-base:25-ubi-latest
```

**Java 25 (JRE with profiler):**
```dockerfile
FROM ghcr.io/netcracker/qubership-java-base-prof:25-ubi-latest
```

### Python UBI Images

The image runs as `appuser` (UID 10001, GID 0) in `/app`. Python and pip use the virtual environment at `/opt/venv`. The environment is writable by `appuser` and group 0, so application builds can install dependencies with the default user or an arbitrary UID in group 0.

Mount corporate CA certificates under `/tmp/cert`. The inherited entrypoint adds them to a CA bundle under `/tmp/ca-trust` before the application starts and points `SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE`, `AWS_CA_BUNDLE`, `PIP_CERT`, and every other exported variable set to `/etc/ssl/certs/ca-certificates.crt` at it, so the HTTP, S3, and pip clients trust them. See [Adding Custom Certificates](#adding-custom-certificates).

```dockerfile
FROM ghcr.io/netcracker/qubership-python-base:3.14-ubi-latest
COPY requirements.txt .
RUN python -m pip install --no-cache-dir \
      --extra-index-url https://download.pytorch.org/whl/cpu -r requirements.txt
COPY app.py .
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8000"]
```

Build from the repository root.

```sh
docker build -f images/core-ubi/Dockerfile -t qubership-core-base:ubi-local .
for series in 3.14 3.15; do
  docker build -f "images/python-$series-ubi/Dockerfile" \
    --build-arg BASE_IMAGE=qubership-core-base:ubi-local \
    -t "qubership-python-base:$series-ubi-local" .
done
```

For Python 3.15 updates, change `PYTHON_VERSION` in its Dockerfile. If the pinned uv image does not know that version yet, bump the `ghcr.io/astral-sh/uv` tag too.

### Node.js Alpine Images

Use `24-alpine-latest` for Node.js 24 or `26-alpine-latest` for Node.js 26.

```dockerfile
FROM ghcr.io/netcracker/qubership-nodejs-base:24-alpine-latest
COPY package.json package-lock.json ./
RUN npm ci --omit=dev
COPY app.js .
CMD ["node", "app.js"]
```

The image runs as `appuser` (UID 10001, GID 0) in `/app`. Mount corporate CA certificates under `/tmp/cert` at runtime. The entrypoint adds them to a CA bundle under `/tmp/ca-trust` before Node.js starts and points `SSL_CERT_FILE` at it; `NODE_USE_SYSTEM_CA=1` makes Node.js TLS clients read that file. See [Adding Custom Certificates](#adding-custom-certificates).

Alpine provides English ICU locale data by default. For server-side formatting in other locales, install `icu-data-full` as root in the application image.

To build both the core image and a Node.js variant from the local checkout, run the following from the repository root.

```sh
docker build -f images/core-alpine/Dockerfile -t qubership-core-base:alpine-local .
docker build -f images/node-24-alpine/Dockerfile \
  --build-arg BASE_IMAGE=qubership-core-base:alpine-local \
  -t qubership-nodejs-base:24-alpine-local .
docker build -f images/node-26-alpine/Dockerfile \
  --build-arg BASE_IMAGE=qubership-core-base:alpine-local \
  -t qubership-nodejs-base:26-alpine-local .
```

## Common Features

- Based on Alpine Linux 3.24 or Red Hat UBI 10 (minimal), depending on the flavour
- Pre-configured with essential security settings
- Built-in certificate management (including Kubernetes service account certificates)
- User management with nss_wrapper support
- Volume management for certificates and NSS data
- Graceful shutdown handling
- Initialization script support
- UTF-8 locale configuration
- Multi-platform support (linux/amd64, linux/arm64)

## Base Alpine Image Details

- **Base Image**: `alpine:3.24.2`
- **Default User**: `appuser` (UID: 10001)
- **Default Home**: `/app`
- **Default Language**: `en_US.UTF-8`

### Dependencies

- `ca-certificates`: Latest version
- `curl`: Latest version
- `bash`: Latest version
- `nss_wrapper`: Latest version

### Volume Mounts

- `/tmp`
- `/etc/env`
- `/app/nss`
- `/etc/secret`
- `/etc/ssl/certs`
- `/usr/local/share/ca-certificates`

## Java Alpine Image Details

### Java 21 Image

- **Base Image**: `alpine:3.24.2` (via core base image)
- **Java Version**: Amazon Corretto 21 (JDK)
- **Default User**: `appuser` (UID: 10001)
- **Default Home**: `/app`
- **Default Language**: `en_US.UTF-8`

#### Additional Dependencies

- `amazon-corretto-21`: Latest version (from the Amazon Corretto apk repository)
- `p11-kit-trust`: Latest version
- `ssl_client`: Latest version
- `fontconfig`: Latest version
- `font-dejavu`: Latest version
- `procps-ng`: Latest version
- `curl`: Latest version
- `bash`: Latest version
- `libstdc++`: Latest version
- `nss_wrapper`: Latest version
- And all base Alpine dependencies

#### Java 21 Environment Variables

- `JAVA_HOME`: `/usr/lib/jvm/java-21-amazon-corretto`
- `MALLOC_ARENA_MAX`: 2
- `MALLOC_MMAP_THRESHOLD_`: 131072
- `MALLOC_TRIM_THRESHOLD_`: 131072
- `MALLOC_TOP_PAD_`: 131072
- `MALLOC_MMAP_MAX`: 65536

### Java 25 Images

- **Base Image**: `alpine:3.24.2` (via core base image)
- **Java Version**: Amazon Corretto 25 (minimal `jlink` runtime)
- **Default User**: `appuser` (UID: 10001)
- **Default Home**: `/app`
- **Default Language**: `en_US.UTF-8`

#### Additional Dependencies

- Amazon Corretto 25 runtime: built via `jlink` from the `amazoncorretto:25-alpine-jdk` image and copied into `/usr/lib/jvm/java-25-amazon-corretto`
- `p11-kit-trust`: Latest version
- `curl`: Latest version
- `bash`: Latest version
- `nss_wrapper`: Latest version
- And all base Alpine dependencies

#### Java 25 Environment Variables

- `JAVA_HOME`: `/usr/lib/jvm/java-25-amazon-corretto`
- `MALLOC_ARENA_MAX`: 2
- `MALLOC_MMAP_THRESHOLD_`: 131072
- `MALLOC_TRIM_THRESHOLD_`: 131072
- `MALLOC_TOP_PAD_`: 131072
- `MALLOC_MMAP_MAX`: 65536

#### Java 25 ATP Images

- **Base Image**: `qubership-java-base:25-alpine-latest` (via java 25 base image)
- **Java Version**: Amazon Corretto 25 (minimal `jlink` runtime)
- **Default User**: `appuser` (UID: 10001)
- **Default Home**: `/app`
- **Default Language**: `en_US.UTF-8`

#### Disclaimer

This image does not test RO fs, due to being a base image needed only for running JUnit ITs and uploading them to remote
S3 instance/storage.

#### Additional Dependencies

- `maven`: 3.9.16, installed from the Apache distribution (`repo.maven.apache.org`) into `/opt/maven` with
  `mvn` symlinked to `/usr/bin/mvn`. The `maven` apk package is not used, because it pulls in a full OpenJDK
  on top of the JRE the base image already provides. Version is managed by renovate via the `MAVEN_VERSION`
  build arg.
- `rclone`: Latest Version
- And all base Java 25 dependencies

The local Maven repository is set to `/app/.m2/repository` (global `settings.xml` in `/opt/maven/conf`) and is
warmed up at build time with the plugins a `mvn verify` run needs, so ITs can run offline (`mvn -o`).

After Maven finishes, the runner uploads `allure-results/` and the complete
`target/surefire-reports/` directory to sibling `allure-results/` and `surefire-reports/`
folders under `ATP_STORAGE_DESTINATION_PATH`. A missing Surefire reports directory is skipped.
A failed Surefire upload makes the run fail when Maven and the Allure upload succeed;
Maven failures retain precedence over upload failures.

#### Java 25 ATP Environment Variables

- `ATP_STORAGE_BUCKET`: Required Bucket name for S3
- `ATP_STORAGE_PROVIDER`: Required S3 provider name
- `ATP_STORAGE_USERNAME`: Required S3 access key ID
- `ATP_STORAGE_PASSWORD`: Required S3 secret access key
- `ATP_STORAGE_REGION`: Required region of S3 storage
- `ATP_STORAGE_DESTINATION_PATH`: Required path to S3 bucket folder
- `ATP_STORAGE_SERVER_URL`: Required custom S3 endpoint
- `ATP_STORAGE_RESULTS_BASE_URL`: Optional HTTP(S) viewer root that maps directly to the bucket contents, without the bucket
  name or run path. After a successful results upload, the runner logs this URL with `ATP_STORAGE_DESTINATION_PATH`
  appended. Post-processed files may appear later. If unset or empty, no browser URL is logged.

For example, set `ATP_STORAGE_RESULTS_BASE_URL=https://atp3-results-cpcap.atp3prod.managed.netcracker.cloud` and
`ATP_STORAGE_DESTINATION_PATH=result/saas-rnd-cap-01/next-3/2026-10-14_20-57-57` to log:

```text
Test results URL: https://atp3-results-cpcap.atp3prod.managed.netcracker.cloud/result/saas-rnd-cap-01/next-3/2026-10-14_20-57-57/
```

### Nginx Alpine Image Details

- **Base Image**: `ghcr.io/netcracker/qubership-core-base:alpine-latest` (Alpine 3.24.2)
- **NGINX Version**: 1.31.9
- **Default Language**: `en_US.UTF-8`

#### Features and modules

- HTTP/2, SSL/TLS, gunzip, gzip static
- Lua (LuaJIT 2.1) with lua-nginx-module, lua-resty-core, lua-resty-lrucache (lua-resty-core requires an exact lua-nginx-module version, so both are always updated together)
- Brotli compression (ngx_brotli, dynamic module)
- OpenTelemetry instrumentation (nginx-otel native module by nginxinc), linked against the Alpine `grpc` package
- auth_request, sub filter, stub_status, headers-more
- Prometheus metrics via [nginx-lua-prometheus](https://github.com/knyar/nginx-lua-prometheus)

The image inherits all base Alpine features (certificate management, nss_wrapper, init.d scripts, signal handling, etc.).

Probe snippets are shipped at `/etc/nginx/base-image-conf/probes-locations.conf` (`/probes/live`, `/probes/ready`, `/health`). Include that file from the server block in your `nginx.conf`.

#### Monitoring (Prometheus)

The [nginx-lua-prometheus](https://github.com/knyar/nginx-lua-prometheus) library is installed to `/usr/local/lib/lua/nginx-lua-prometheus` — the same location as in the legacy `docker-nginx-base` image, so existing configurations keep working. The directory is part of the default `LUA_PATH`, so `require("prometheus")` works without extra settings. If you override `lua_package_path`, either end it with `;;` (to keep the default path) or add `/usr/local/lib/lua/nginx-lua-prometheus/?.lua` to it explicitly.

```nginx
http {
    lua_shared_dict prometheus_metrics 10M;

    init_worker_by_lua_block {
        prometheus = require("prometheus").init("prometheus_metrics")
        metric_requests = prometheus:counter("nginx_http_requests_total", "Number of HTTP requests", {"host", "status"})
        metric_connections = prometheus:gauge("nginx_http_connections", "Number of HTTP connections", {"state"})
    }

    log_by_lua_block {
        metric_requests:inc(1, {ngx.var.server_name, ngx.var.status})
    }

    server {
        listen 8080;
        location = /prometheus {
            content_by_lua_block {
                metric_connections:set(ngx.var.connections_active, {"active"})
                prometheus:collect()
            }
        }
    }
}
```

Note: `init_worker_by_lua*` runs in every worker process, so `worker_processes auto;` may noticeably increase memory and CPU usage. Prefer an explicit (small) number of workers.

## Base UBI Image Details

- **Base Image**: `registry.access.redhat.com/ubi10/ubi-minimal` (RHEL 10, glibc 2.39)
- **Default User**: `appuser` (UID: 10001)
- **Default Home**: `/app`
- **Default Language**: `en_US.UTF-8`

### Dependencies

- `ca-certificates`, `p11-kit-trust`: system trust store management
- `bash`, `findutils`, `tar`, `gzip`, `unzip`, `procps-ng`, `shadow-utils`: runtime utilities (the Alpine flavour gets these from BusyBox)
- `nss_wrapper-libs`: user resolution under a random UID
- `libstdc++`: C++ runtime
- `glibc-langpack-en`: `en_US.UTF-8` locale
- `curl-minimal`: comes with the UBI base image

### Trust Store Layout

RHEL keeps the system trust store under `/etc/pki`, but the image moves the writable directories to the
Debian/Alpine paths and symlinks the RHEL ones onto them, so everything that has the RHEL locations compiled in
(OpenSSL, curl, p11-kit) reads the same files as on Alpine:

- `/usr/local/share/ca-certificates` is a real directory; `/etc/pki/ca-trust/source/anchors` is a symlink to
  it, so p11-kit picks up the certificates a downstream image adds there at build time
- `/etc/ssl/certs` is a real directory; `/etc/pki/tls/certs` is a symlink to it
- `/etc/ssl/certs/ca-certificates.crt` is the CA bundle of the image, which the entrypoint copies to
  `/tmp/ca-trust` with the certificates from `/tmp/cert` (see [Adding Custom Certificates](#adding-custom-certificates));
  `/etc/pki/tls/certs/ca-bundle.crt`, `/etc/pki/tls/cert.pem` and `/etc/ssl/cert.pem` are symlinks to it
- `update-ca-certificates`, for a downstream image that adds CAs at build time, is a wrapper around `trust extract --format=pem-bundle` (see
  [images/core-ubi/update-ca-certificates](images/core-ubi/update-ca-certificates)) instead of the RHEL
  native `update-ca-trust extract`, which would additionally require `/etc/pki/ca-trust/extracted` to be
  writable. The base CAs still come from `/usr/share/pki/ca-trust-source`, so nothing under `/etc/pki` is
  written at runtime

### Volume Mounts

The same list as for the Alpine flavour:

- `/tmp`
- `/etc/env`
- `/app/nss`
- `/etc/secret`
- `/etc/ssl/certs`
- `/usr/local/share/ca-certificates`

## Java UBI Image Details

### Java 21 Image

- **Base Image**: `registry.access.redhat.com/ubi10/ubi-minimal` (via the UBI core base image)
- **Java Version**: Amazon Corretto 21 (full JDK, no `jlink` slimming, mirroring the Alpine Java 21 image)
- **Default User**: `appuser` (UID: 10001)
- **Default Home**: `/app`
- **Default Language**: `en_US.UTF-8`

#### Additional Dependencies

- `java-21-amazon-corretto-devel`: installed directly from the official Amazon repository
  (`https://yum.corretto.aws`); it is the only RPM flavour Amazon publishes for Corretto and provides the full
  JDK (equivalent to the `amazon-corretto-21` apk package used by the Alpine image)
- `fontconfig`, `dejavu-sans-fonts`: headless AWT font rendering for the diagnostic tooling (same purpose as
  `fontconfig`/`font-dejavu` on the Alpine flavour)
- And all UBI base image dependencies

#### Java 21 Environment Variables

Identical to the Alpine flavour:

- `JAVA_HOME`: `/usr/lib/jvm/java-21-amazon-corretto`
- `JAVA_CERTIFICATE_FILE_LOCATION`: `/etc/ssl/certs/java/cacerts`
- `MALLOC_ARENA_MAX`: 2
- `MALLOC_MMAP_THRESHOLD_`: 131072
- `MALLOC_TRIM_THRESHOLD_`: 131072
- `MALLOC_TOP_PAD_`: 131072
- `MALLOC_MMAP_MAX`: 65536

### Java 25 Images

- **Base Image**: `registry.access.redhat.com/ubi10/ubi-minimal` (via the UBI core base image)
- **Java Version**: Amazon Corretto 25 (minimal `jlink` runtime)
- **Default User**: `appuser` (UID: 10001)
- **Default Home**: `/app`
- **Default Language**: `en_US.UTF-8`

#### Additional Dependencies

- Amazon Corretto 25 runtime: built via `jlink` from the `java-25-amazon-corretto-devel` package of the
  official Amazon repository (`https://yum.corretto.aws`) and copied into `/usr/lib/jvm/java-25-amazon-corretto`.
  The build stage runs in the same UBI image the runtime image is based on, so the runtime is linked against
  the exact same glibc. The package name pins the Java major version, patch updates are picked up on every rebuild.
- And all UBI base image dependencies

#### Java 25 Environment Variables

Identical to the Alpine flavour:

- `JAVA_HOME`: `/usr/lib/jvm/java-25-amazon-corretto`
- `JAVA_CERTIFICATE_FILE_LOCATION`: `/etc/ssl/certs/java/cacerts`
- `MALLOC_ARENA_MAX`: 2
- `MALLOC_MMAP_THRESHOLD_`: 131072
- `MALLOC_TRIM_THRESHOLD_`: 131072
- `MALLOC_TOP_PAD_`: 131072
- `MALLOC_MMAP_MAX`: 65536

### Qubership Profiler Integration

The Java profiler images (Alpine Java 21, Alpine Java 25, UBI Java 21 and UBI Java 25 profiler variants) include built-in support for the Qubership profiler:

- **Profiler Version**: 4.0.7 (configurable via build arg `QUBERSHIP_PROFILER_VERSION`)
- **Artifact Source**: Configurable via build arg `QUBERSHIP_PROFILER_ARTIFACT_SOURCE` (local or remote from Maven Central)
- **Enable Profiler**: Set environment variable `NC_DIAGNOSTIC_MODE=prod` (the images default to `off`); see
  [Using the Qubership Profiler](#using-the-qubership-profiler)
- **Profiler Directory**: `/app/diag`
- **Dump Directory**: `/app/diag/dump`
- **Multi-platform Support**: Automatically downloads platform-specific artifacts based on `TARGETOS` and `TARGETARCH` build args

### Certificate Management

- **Certificate Location**: `/etc/ssl/certs/java/cacerts` (Java keystore of the image). When certificates are
  added at start, the JVM reads `/tmp/ca-trust/java-cacerts` instead, through
  `$JAVA_HOME/lib/security/jssecacerts`; see [Adding Custom Certificates](#adding-custom-certificates)
- **Certificate Password**: Configurable via `CERTIFICATE_FILE_PASSWORD` environment variable
- **Certificate Sources**: 
  - `/tmp/cert/` directory (`.crt`, `.cer`, or `.pem` files)
  - Kubernetes service account certificates from `/var/run/secrets/kubernetes.io/serviceaccount/ca.crt`
- **Available at build time**: the keystore is populated with the system CA anchors in the image itself, not
  only by the entrypoint. The entrypoint rebuilds it on container start only where `/etc/ssl/certs/java` is writable
  (otherwise the JVM reads `/tmp/ca-trust/java-cacerts` through `jssecacerts`), and it does not run during a
  `docker build`, so a `RUN` step of a downstream image that does TLS (Quarkus augmentation, Keycloak's
  `kc.sh build`) reads the keystore as the image ships it. An empty keystore fails such steps with
  `KeyStoreException: problem accessing trust store`

## Directory Structure

```
/app
├── init.d/          # Initialization scripts
├── nss/             # NSS wrapper data
├── ncdiag/          # Diagnostic and troubleshooting data (base image)
├── diag/            # Profiler diagnostics (Java profiler images only)
│   ├── lib/        # Profiler libraries
│   └── dump/       # Profiler dumps
└── volumes/
    └── certs/      # Certificate storage
```

## Security Features

- Non-root user execution (UID: 10001)
- Secure certificate handling
- Proper file permissions
- Volume isolation for sensitive data
- NSS wrapper integration

## Initialization Process

The entrypoint script performs the following operations:

1. **Restores volume data**: Copies certificate data from `/app/volumes/certs/` to the appropriate certificate locations
2. **Creates user if necessary**: Uses nss_wrapper to create the appuser entry if the user doesn't exist in `/etc/passwd`
3. **Builds the trust store under `/tmp/ca-trust`** from the CA bundle of the image and the certificates in `/tmp/cert/` and the Kubernetes service account directory, and points the runtimes at it; see [Adding Custom Certificates](#adding-custom-certificates). The output of `keytool` is printed in the log format with the `DEBUG` level, so it is shown only when `IMAGE_LOG_LEVEL` (or `LOG_LEVEL`) is `DEBUG`; where `keytool` fails, its `keytool error:` line is also part of the `ERROR`
4. **Loads profiler bootstrap** (Java profiler images only): Sources `/app/diag/diag-bootstrap.sh` to make profiler functions available
5. **Executes initialization scripts**: Runs all `.sh` scripts from `/app/init.d/` in alphabetical order (only in non-interactive mode)
6. **Runs the main application**: Executes the provided command with proper signal handling and crash dump collection

### Adding Custom Certificates

Certificates can be added in two ways:

1. **Manual placement**: Place your certificates (`.crt`, `.cer`, or `.pem` files with one or more `-----BEGIN CERTIFICATE-----` blocks) in the `/tmp/cert/` directory, for example by mounting a Secret there.

2. **Kubernetes integration**: The image loads the `.crt`, `.cer`, and `.pem` files of `/var/run/secrets/kubernetes.io/serviceaccount/`, such as `ca.crt`, when the directory is mounted.

On every start, the entrypoint writes `/tmp/ca-trust/ca-certificates.crt`, the CA bundle of the image followed by these certificates, and points the runtimes at it. Only `/tmp` has to be writable, for any UID and GID the container runs as. The bundle is rebuilt from scratch, so a certificate removed from `/tmp/cert` is no longer trusted after the container restarts.

| Runtime | How it reads the bundle |
| --- | --- |
| OpenSSL, curl, Go, Python `ssl` | `SSL_CERT_FILE`, which the entrypoint sets to `/tmp/ca-trust/ca-certificates.crt` |
| Node.js | `SSL_CERT_FILE`, read because the Node.js images set `NODE_USE_SYSTEM_CA=1` |
| Python `requests`, `boto3`, pip, and other programs configured with a variable | Every exported variable whose value is `/etc/ssl/certs/ca-certificates.crt`, such as `REQUESTS_CA_BUNDLE`, `AWS_CA_BUNDLE`, and `PIP_CERT` in the Python images, or `CURL_CA_BUNDLE` and `GIT_SSL_CAINFO` where the deployment sets them so, is switched to `/tmp/ca-trust/ca-certificates.crt` |
| Java | `/tmp/ca-trust/java-cacerts`, the system anchors plus these certificates. `$JAVA_HOME/lib/security/jssecacerts` links to it, and the JVM reads `jssecacerts` in place of `cacerts` when it exists, so no JVM option is set. The keystore password is `CERTIFICATE_FILE_PASSWORD` (default: `changeit`). Each certificate that the image bundle lacks adds about 0.3 s to the start, because `keytool` imports one at a time; certificates of a mounted bundle that the image already trusts are skipped |

A variable the deployment sets to another file is kept, and a `-Djavax.net.ssl.trustStore` the application passes takes precedence over `jssecacerts`. When no certificate is found, the runtimes use the trust store of the image. The entrypoint then removes the files an earlier start wrote under `/tmp/ca-trust` and writes nothing there, except the Java keystore where a volume hides the keystore of the image and that volume is not writable. A file under `/tmp/ca-trust` that the entrypoint cannot remove, for example because another UID owns the directory, is logged as an `ERROR` that names the file and the runtime that still reads it.

Where `/etc/ssl/certs` or `/etc/ssl/certs/java` is writable, as with the `emptyDir` volumes older charts mount there, the entrypoint also copies the bundle to `/etc/ssl/certs/ca-certificates.crt` and the keystore to `/etc/ssl/certs/java/cacerts`, for programs that read these paths directly. Such volumes are not needed otherwise.

The entrypoint logs each of the following problems as an `ERROR`, for example `Skipped /tmp/cert/broken.crt: no PEM certificate block (-----BEGIN CERTIFICATE-----) found`, and starts anyway:

- a file or directory under `/tmp/cert` or the service account directory that cannot be read;
- a file that holds no certificate block, or holds a block that is not shaped as an X.509 certificate;
- `/tmp` that is not writable, so the trust store cannot be written;
- in the Java images, a certificate `keytool` rejects (the `ERROR` line carries the `keytool error:` text), a keystore that cannot be built, for example without `/usr/bin/trust`, and no keystore at all, when neither `/tmp/ca-trust/java-cacerts` nor `JAVA_CERTIFICATE_FILE_LOCATION` exists, so Java trusts no CA;
- a file under `/tmp/ca-trust` from an earlier start that cannot be removed, which keeps a CA removed from `/tmp/cert` trusted;
- no CA bundle in the image.

A failed copy to `/etc/ssl/certs/ca-certificates.crt` or `JAVA_CERTIFICATE_FILE_LOCATION` is logged as a `WARN` and is not one of these problems: the runtimes read the trust store under `/tmp/ca-trust`, and only programs that open those paths directly miss the certificates.

Set `CA_LOAD_STRICT=true` to stop the start on any of them instead: after the `ERROR` lines, the entrypoint logs `Stopping: CA_LOAD_STRICT=true and the ERROR lines above report <n> problem(s) loading the CA certificates. ...` and exits with code 1 before the application runs, so the Pod fails its start rather than serving without the CA.

### Testing Python and Node.js Images

Use the `python-run` or `node-run` suite to check the runtime and package manager. The `tls` suite makes an HTTPS request with the image's own runtime (Go and curl in the core images, Java in the Java images). It checks rejection before CA import, then checks certificates mounted under `/tmp/cert` and in the Kubernetes service account directory: with a read-only filesystem and arbitrary UID, with only `/tmp` writable as in Kubernetes, with the `emptyDir` volumes of older charts, that the CAs of the image stay trusted, that a removed CA is not trusted after a restart, which variables point at the bundle, a file under `/tmp/ca-trust` left by another UID that cannot be removed, a Java image left with no keystore, a keystore at `JAVA_CERTIFICATE_FILE_LOCATION` kept when it cannot be rewritten, a read-only `/tmp` with a single CA and with a bundle larger than 64 KiB, that no variable points at a trust store that was not written, and that every problem listed above stops the start under `CA_LOAD_STRICT`. Each negative check accepts only a rejection for an unknown CA, so a host name mismatch fails it, and the suite checks that each client reports that mismatch.

```sh
./tests/test-suite.sh qubership-python-base:3.14-ubi-local python-run
./tests/test-suite.sh qubership-nodejs-base:24-alpine-local node-run
./tests/test-suite.sh qubership-python-base:3.14-ubi-local tls
```

### Adding Initialization Scripts

Place your initialization scripts (`.sh` files) in `/app/init.d/`. They will be executed in alphabetical order before the main application starts.

### Using the Qubership Profiler

The Java profiler images (Alpine Java 21, Alpine Java 25, UBI Java 21 and UBI Java 25) set `NC_DIAGNOSTIC_MODE=off`, so
the profiler is off by default. To enable it, set `NC_DIAGNOSTIC_MODE=prod` in the container environment:

```bash
docker run -e NC_DIAGNOSTIC_MODE=prod <your-image>
```

The entrypoint reads the variable when the container starts, so set it with `-e`, with `ENV` in a Dockerfile, or in the
container's `env` in a Kubernetes pod spec. `PROFILER_ENABLED` is a legacy variable that the profiler bootstrap reads
only when `NC_DIAGNOSTIC_MODE` is unset or empty, so `PROFILER_ENABLED=true` alone has no effect on these images. The
other `NC_DIAGNOSTIC_*` variables are listed in the profiler's
[environment variables reference](https://github.com/Netcracker/qubership-profiler-agent/blob/v4.0.7/backend/docs/add-cdt-agent.md#environment-variables-of-cdt-agent-itself).

The profiler will automatically:
- Load the profiler agent from `/app/diag/lib/agent.jar`
- Set up dump directory at `/app/diag/dump`
- Configure Java tool options for profiling via `JAVA_TOOL_OPTIONS`
- Provide crash dump functionality via `send_crash_dump` function

The profiler agent is automatically loaded via `diag-bootstrap.sh` script sourced in the entrypoint.

## Signal Handling

The images include comprehensive signal handling for graceful shutdowns and proper process management. They support all standard Linux signals (SIGHUP, SIGINT, SIGQUIT, SIGTERM, etc.) and ensure proper cleanup on container termination. 

For SIGTERM signals, there is a 10-second delay to prevent 503/502 errors during deployment rollouts. The entrypoint script properly forwards all signals to the child process and handles exit codes appropriately.

**Note**: Signal handling is disabled when running in interactive shell mode (`bash` or `sh` commands) to avoid interfering with terminal signal handling.

## Logging

This project provides a helper logging function named `log` used by the entrypoint script. Below are usage examples and important interpreter limitations.
The log function is exported from entrypoint script and is available only to child processes that are Bash. For example, `bash -c 'log INFO "msg"'` works, but `sh -c 'log ...'` will not.

custom_script.sh
```bash
#!/usr/bin/env bash
log INFO Hi
```
Log output:
```bash
#> ./custom_script.sh
[2026-01-22T08:58:47.000] [INFO] [request_id=-] [tenant_id=-] [thread=-] [class=-] [custom_script.sh] Hi 
```

## Read-only mode support
If you need to run a container in a read-only host environment, you must mount the required writable paths as --tmpfs volumes or as emptyDir volumes in Kubernetes.

* `/tmp` - to persist temporary files, and for the trust store built from `/tmp/cert` at start. The processes the entrypoint starts need no other path for certificates. A program that reads `/etc/ssl/certs/ca-certificates.crt` itself, such as an nginx `*_trusted_certificate` directive, and a command run with `kubectl exec` or an exec probe, which does not inherit `SSL_CERT_FILE`, need `/etc/ssl/certs` writable or a configuration that points at `/tmp/ca-trust/ca-certificates.crt`
* `/etc/env` - to manage environment configurations
* `/app/nss` - to manage NSS (Network Security Services) data
* `/app/ncdiag` - to store diagnostic and troubleshooting data
* `/var/log` and `/var/cache/nginx/*` - for NGINX image (logs and cache directories)

The list is the same for the Alpine and the UBI flavour, and no path under `/etc/pki` has to be writable. See
[Adding Custom Certificates](#adding-custom-certificates) for the trust store under `/tmp`.


## Contributing

Please read [CONTRIBUTING.md](CONTRIBUTING.md) for details on our code of conduct and the process for submitting pull requests.

## License

This project is licensed under the terms specified in the [LICENSE](LICENSE) file.
