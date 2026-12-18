---
name: qubership-dockerfile-usage
description: "Use when writing or editing a Dockerfile for a Qubership service in Go, Java, NGINX, or another runtime: which Qubership base image and tag to build on, and the runtime contract the image sets (user `10001:0`, `--chown=10001:0`, the base entrypoint, `/app/init.d`)."
---

# Qubership Dockerfile authoring

The runtime stage of a Qubership service starts `FROM` an image published by
[qubership-core-base-images](https://github.com/Netcracker/qubership-core-base-images). The image's entrypoint loads
mounted CA certificates into the trust store, runs `/app/init.d` scripts, forwards signals to the service, and on the
profiler images collects a crash dump. A runtime stage on `alpine`, `amazoncorretto`, `eclipse-temurin`, or another
public image has none of this. A builder stage may use any image.

## Base images

Every image runs as `appuser` (UID `10001`, group `0`) with `/app` as home and working directory, and is published for
`linux/amd64` and `linux/arm64`.

- `ghcr.io/netcracker/qubership-core-base:alpine-<version>` or `:ubi-<version>`
  Go and other native binaries, scripts, and runtimes installed on top, such as Python or Node.js (see **Packages**
  under [Runtime contract](#runtime-contract)).
- `ghcr.io/netcracker/qubership-java-base:25-alpine-<version>` or `:25-ubi-<version>`
  Java 25, a `jlink` runtime of Amazon Corretto. The default for Java services.
- `ghcr.io/netcracker/qubership-java-base-prof:25-alpine-<version>` or `:25-ubi-<version>`
  Java 25 with the Qubership profiler.
- `ghcr.io/netcracker/qubership-java-base-prof:21-alpine-<version>` or `:21-ubi-<version>`
  Java 21, the full Amazon Corretto JDK with the Qubership profiler. For services that have not moved to Java 25.
- `ghcr.io/netcracker/qubership-nginx-base:alpine-<version>`
  NGINX with Lua, Brotli, and OpenTelemetry.

Alpine is the default flavour. Take `ubi-` when the service needs glibc, for example a binary or a native library
linked against it, or when the product requires a Red Hat base. Both flavours have the same entrypoint, user, and
volumes.

The profiler in the `-prof` images stays off until the deployment sets `NC_DIAGNOSTIC_MODE=prod`, because the images
set it to `off`. `PROFILER_ENABLED=true` has no effect on these images: the profiler bootstrap reads that
legacy variable only when `NC_DIAGNOSTIC_MODE` is empty.

## Tags

- Take `<version>` from the other Dockerfiles of the repository, so every image of the service moves to a new base
  release together. In a repository without one, take the latest
  [release](https://github.com/Netcracker/qubership-core-base-images/releases). All images of one release share the
  version, and the `alpine-` and `ubi-` tags start with release 2.5.0.
- Qubership services usually pin the digest as well (`:alpine-<version>@sha256:<digest>`) and let Renovate update
  both; keep the style the repository uses.

## Runtime contract

- **User.** The base image sets `USER 10001:0`, and the platform depends on group `0`: OpenShift starts a container
  with a random UID in group `0`, so every file the service reads or writes has to be accessible to that group. Leave
  `USER` as the base sets it, except on NGINX (see [NGINX frontend](#nginx-frontend)). After a `USER root` step,
  return with `USER 10001:0`.
- **Ownership.** Copy every file with `--chown=10001:0`. Add `--chmod=555` to a binary and `--chmod=444` to a single
  file the service only reads, such as `application.yaml`. On a directory copy, `444` also removes the execute bit the
  service needs to open the directories.
- **Entrypoint.** Keep the base `ENTRYPOINT` and give the service command as `CMD` in exec form: an `ENTRYPOINT` of
  your own replaces the base one. On `SIGTERM` the entrypoint waits `SIGTERM_EXIT_DELAY` seconds (default `10`) before
  it forwards the signal, to avoid 502 and 503 errors during a rollout.
- **No `sh` or `bash` in front of `CMD`.** The entrypoint treats a command that starts with `sh` or `bash` as an
  interactive shell and `exec`s it directly, without init scripts, signal forwarding, or the crash dump.
  `CMD ["sh", "-c", "java $JAVA_OPTS -jar app.jar"]` loses all three. JVM options have their own channel (see
  [JVM options and paths](#jvm-options-and-paths)).
- **Init scripts.** Every `*.sh` file in `/app/init.d/` runs before the service, in name order, each in its own `sh`
  process. The shebang line is ignored, so write the scripts in POSIX shell: on Alpine `sh` is BusyBox. A script that
  exits non-zero stops the container with exit code `127`. A variable a script exports does not reach the service.
- **Packages.** The runtime images are minimal on purpose. To add a package the service needs at runtime, switch to
  `USER root`, run `apk add --no-cache` on Alpine or `microdnf install -y` on UBI, and return to `USER 10001:0`.
- **Writable paths.** Under a read-only root filesystem the service writes only to mounted paths. The deployment mounts
  the ones the base image needs: `/tmp`, `/etc/env`, `/app/nss`, `/app/ncdiag`, and `/etc/ssl/certs/java` on the Java
  images or `/etc/ssl/certs` on the others, plus `/var/log` and `/var/cache/nginx/*` on NGINX. Write temporary files
  to `/tmp`; a service that writes anywhere else needs one more mount.

## Go service

The builder stage is ordinary Go and is not shown here. The runtime stage needs only these lines:

```dockerfile
FROM ghcr.io/netcracker/qubership-core-base:alpine-<version>
COPY --chown=10001:0 --chmod=555 --from=builder /out/<service> /app/<service>
CMD ["/app/<service>"]
```

## Java service

The build tool builds the application before `docker build`, and the Dockerfile copies its output. The templates show
Maven paths; under Gradle the same files are in `build/quarkus-app/` and `build/libs/`. Both templates copy the
dependencies and the application code as separate layers, so a commit that changes only the code reuses the dependency
layer.

### Quarkus

The default `fast-jar` package type writes the application to `target/quarkus-app/`. Copy the whole directory:

```dockerfile
FROM ghcr.io/netcracker/qubership-java-base:25-alpine-<version>
COPY --chown=10001:0 target/quarkus-app/lib/ /app/lib/
COPY --chown=10001:0 target/quarkus-app/*.jar /app/
COPY --chown=10001:0 target/quarkus-app/app/ /app/app/
COPY --chown=10001:0 target/quarkus-app/quarkus/ /app/quarkus/
EXPOSE 8080
CMD ["java", "-jar", "/app/quarkus-run.jar"]
```

### Spring Boot

A Spring Boot jar carries its dependencies inside. Extract it into layers in a builder stage (Spring Boot 3.3 or
later):

```dockerfile
FROM ghcr.io/netcracker/qubership-java-base:25-alpine-<version> AS layers
COPY --chown=10001:0 target/<artifact>-*.jar /app/application.jar
RUN java -Djarmode=tools -jar /app/application.jar extract --layers --destination /app/extracted

FROM ghcr.io/netcracker/qubership-java-base:25-alpine-<version>
COPY --chown=10001:0 --from=layers /app/extracted/dependencies/ /app/
COPY --chown=10001:0 --from=layers /app/extracted/spring-boot-loader/ /app/
COPY --chown=10001:0 --from=layers /app/extracted/snapshot-dependencies/ /app/
COPY --chown=10001:0 --from=layers /app/extracted/application/ /app/
EXPOSE 8080
CMD ["java", "-jar", "/app/application.jar"]
```

Spring Boot's `spring-boot:build-image` does not fit this base: it builds with Cloud Native Buildpacks, whose image
starts through the buildpacks launcher and runs a JVM the buildpack installs.

### Jib

Jib (`jib-maven-plugin`, `quarkus-container-image-jib`) replaces the base `ENTRYPOINT` with its own `java` command. Set
the entrypoint to `INHERIT` and give the `java` command as the arguments: the base image sets no `CMD`, so with
`INHERIT` alone the container starts with no command and exits at once.

```xml
<container>
  <entrypoint>INHERIT</entrypoint>
  <args>
    <arg>java</arg>
    <arg>-cp</arg>
    <arg>@/app/jib-classpath-file</arg>
    <arg>@/app/jib-main-class-file</arg>
  </args>
</container>
```

In Quarkus the same goes in `application.properties`. The application lands in `/home/jboss`, the working directory
Quarkus sets:

```properties
quarkus.jib.jvm-entrypoint=INHERIT
quarkus.jib.jvm-arguments=java,-Djava.util.logging.manager=org.jboss.logmanager.LogManager,-jar,quarkus-run.jar
```

### JVM options and paths

- Start `java` from `PATH`, as the templates above do. The Java images ship Amazon Corretto under
  `/usr/lib/jvm/java-<major>-amazon-corretto`, and a path from an earlier distribution, such as
  `/usr/lib/jvm/java-21-openjdk/bin/java`, fails at startup.
- Set JVM options that differ per environment, such as the heap size, in the deployment as `X_JAVA_ARGS`, not in `CMD`.
  The entrypoint exports `X_JAVA_ARGS` as `JAVA_TOOL_OPTIONS`, and the profiler bootstrap adds its own options to it.
  Don't set `JAVA_TOOL_OPTIONS` in the Dockerfile: the entrypoint replaces it whenever `X_JAVA_ARGS` is non-empty, and
  on a profiler image in `prod` mode it always is.
- Keep spaces out of the arguments in `CMD`. On the Java images the entrypoint splits the command on whitespace before
  it runs it, so `"-Dname=a b"` reaches `java` as two arguments.

## NGINX frontend

```dockerfile
FROM ghcr.io/netcracker/qubership-nginx-base:alpine-<version>
COPY --chown=10001:0 nginx.conf /etc/nginx/nginx.conf
COPY --chown=10001:0 dist/ /usr/share/nginx/html/
USER 10001:0
CMD ["nginx", "-g", "daemon off;"]
```

- The image sets no `CMD`, so the Dockerfile gives the `nginx` command.
- The image sets its user by name (`USER appuser`), and Kubernetes refuses to start a container with `runAsNonRoot`
  when it cannot read a numeric UID from the image. `USER 10001:0` keeps the same user and makes it numeric.
- Your `nginx.conf` replaces the stock one, which listens on port `80`. Listen on `8080`, and load the dynamic modules
  you use with `load_module`: `modules/ngx_http_brotli_filter_module.so`, `modules/ngx_http_brotli_static_module.so`,
  `modules/ngx_otel_module.so`.
- Include `/etc/nginx/base-image-conf/management-server.conf` in the `http` block (not in a `server` block): it
  adds a server on port `8081` with `/probes/live`, `/probes/ready`, `/health` and `/prometheus`. Point the Kubernetes
  probes and the Prometheus scrape config at `8081`, and never route that port through Ingress. Keep probes and
  `/prometheus` out of the application server on `8080`. `/prometheus` uses the global `prometheus` object from your
  `init_worker_by_lua*` block. Including `probes-locations.conf` in the `8080` server is deprecated.
