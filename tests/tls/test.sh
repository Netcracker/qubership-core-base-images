#!/usr/bin/env bash
set -euo pipefail

SERVER_NAME="$CONTAINER_NAME-tls"
SERVER_IMAGE="$SERVER_NAME-server"
NETWORK="$SERVER_NAME-net"
FIXTURES="$SERVER_NAME-certs"
URL="https://$SERVER_NAME:8443/"
client_dir=""
case "${IMAGE##*/}" in
  qubership-python-base*)
    client=("$IMAGE" python -c "$(cat "$SCRIPT_DIR/client/python.py")")
    ;;
  qubership-nodejs-base*)
    client=("$IMAGE" node -e "$(cat "$SCRIPT_DIR/client/node.js")")
    ;;
  qubership-java-base*)
    client_dir=java-client
    ;;
  qubership-core-base*)
    client_dir=client
    URL="https://$SERVER_NAME.:8443/"
    ;;
  *) exit 0 ;;
esac
[[ -z $client_dir ]] || client=("$SERVER_NAME-client")

CERTS_DIR=$(mktemp -d)
VOLUMES=()
cleanup() {
  docker rm -fv "$SERVER_NAME" >/dev/null 2>&1 || true
  docker network rm "$NETWORK" >/dev/null 2>&1 || true
  docker volume rm "$FIXTURES" "${VOLUMES[@]}" >/dev/null 2>&1 || true
  docker image rm "$SERVER_IMAGE" "$SERVER_NAME-client" >/dev/null 2>&1 || true
  rm -rf "$CERTS_DIR"
}
trap cleanup EXIT

mkdir "$CERTS_DIR/ca" "$CERTS_DIR/kubernetes" "$CERTS_DIR/kubernetes-other" "$CERTS_DIR/server" "$CERTS_DIR/invalid"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=tls-test-ca" \
  -addext "basicConstraints=critical,CA:TRUE" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" \
  -addext "subjectKeyIdentifier=hash" \
  -keyout "$CERTS_DIR/ca.key" -out "$CERTS_DIR/kubernetes/ca.crt"
openssl req -new -newkey rsa:2048 -nodes -subj "/CN=$SERVER_NAME" \
  -keyout "$CERTS_DIR/server/server.key" -out "$CERTS_DIR/server.csr"
cat >"$CERTS_DIR/server.ext" <<EXT
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:$SERVER_NAME
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid:always
EXT
openssl x509 -req -days 1 -in "$CERTS_DIR/server.csr" \
  -CA "$CERTS_DIR/kubernetes/ca.crt" -CAkey "$CERTS_DIR/ca.key" -CAcreateserial \
  -extfile "$CERTS_DIR/server.ext" -out "$CERTS_DIR/server/server.crt"
rm -f "$CERTS_DIR/kubernetes/ca.srl"
cp "$CERTS_DIR/kubernetes/ca.crt" "$CERTS_DIR/ca/ca.pem"
# An unrelated CA, for a service account CA that stays mounted while the CA under /tmp/cert is removed
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=tls-test-other-ca" \
  -keyout "$CERTS_DIR/other-ca.key" -out "$CERTS_DIR/kubernetes-other/ca.crt"
# Files under /tmp/cert that hold no loadable certificate, next to a valid one with CRLF line endings
perl -pe 's/\n/\r\n/' "$CERTS_DIR/kubernetes/ca.crt" >"$CERTS_DIR/invalid/ca.pem"
echo "not a certificate" >"$CERTS_DIR/invalid/broken.crt"
# Well-formed PEM framing around base64 that is not DER ("not a certificate")
printf -- '-----BEGIN CERTIFICATE-----\nbm90IGEgY2VydGlmaWNhdGU=\n-----END CERTIFICATE-----\n' >"$CERTS_DIR/invalid/garbage.crt"
# A DER SEQUENCE that is not a certificate: SEQUENCE { INTEGER 0 }
printf -- '-----BEGIN CERTIFICATE-----\nMAMCAQA=\n-----END CERTIFICATE-----\n' >"$CERTS_DIR/invalid/not-x509.crt"
# A real certificate with one line of its body removed, followed by a valid one in the same file
awk '/BEGIN/ { n = 0 } { if (++n != 3) print }' "$CERTS_DIR/kubernetes-other/ca.crt" >"$CERTS_DIR/invalid/truncated-and-valid.pem"
cat "$CERTS_DIR/kubernetes-other/ca.crt" >>"$CERTS_DIR/invalid/truncated-and-valid.pem"
# A real certificate with one "=" too many at the end of its body, which BusyBox base64 decodes without an error
awk '/END/ { sub(/$/, "=", prev) } NR > 1 { print prev } { prev = $0 } END { print prev }' \
  "$CERTS_DIR/kubernetes-other/ca.crt" >"$CERTS_DIR/invalid/extra-padding.crt"
chmod go+r "$CERTS_DIR/server/server.key"

docker build --build-arg IMAGE="$IMAGE" -t "$SERVER_IMAGE" -f "$SCRIPT_DIR/server/Dockerfile" "$SCRIPT_DIR/server"
if [[ -n $client_dir ]]; then
  docker build --build-arg IMAGE="$IMAGE" -t "${client[0]}" -f "$SCRIPT_DIR/$client_dir/Dockerfile" "$SCRIPT_DIR/$client_dir"
fi

# Transfer fixtures to the daemon so the tests work with remote Docker contexts too.
docker volume create "$FIXTURES" >/dev/null
COPYFILE_DISABLE=1 tar -C "$CERTS_DIR" -cf - ca kubernetes kubernetes-other server invalid |
  docker run --rm -i --network none --user 0 --entrypoint tar \
    --mount "type=volume,src=$FIXTURES,dst=/fixtures" "$IMAGE" -xf - -C /fixtures
docker network create --internal "$NETWORK" >/dev/null
docker run -d --name "$SERVER_NAME" --network "$NETWORK" \
  --mount "type=volume,src=$FIXTURES,volume-subpath=server,dst=/certs,readonly" \
  -e TLS_CERT=/certs/server.crt -e TLS_KEY=/certs/server.key -e TLS_ADDR=:8443 "$SERVER_IMAGE"

# Check readiness inside the isolated network. The client cases below always verify TLS.
wait_for_container "$SERVER_NAME" docker exec "$SERVER_NAME" \
  curl -sfk --noproxy '*' --max-time 1 https://127.0.0.1:8443/ -o /dev/null

run_client() {
  docker run --rm --network "$NETWORK" -e "URL=$URL" "$@" "${client[@]}"
}

# Creates an empty volume that any UID can write to, like an emptyDir in Kubernetes, and prints its name. Unlike a
# tmpfs, the volume keeps its content for the next container that mounts it, as an emptyDir does across container
# restarts.
empty_dir() {
  local name
  name=$(random_name "$SERVER_NAME-empty-dir")
  docker volume create "$name" >/dev/null
  docker run --rm --network none --user 0 --entrypoint chmod \
    --mount "type=volume,src=$name,dst=/volume,volume-nocopy" "$IMAGE" 1777 /volume
  echo "$name"
}

# Prints, one per line, the options of a Pod with `readOnlyRootFilesystem: true`. Kubernetes ignores the VOLUME
# instructions of the image, while Docker turns each of them into a writable volume, so every VOLUME path gets a
# read-only volume with the content of the image instead. Arguments: the option that mounts /tmp, then
# "<volume>:<path>" for each emptyDir volume the chart mounts.
k8s_read_only_params() {
  local tmp_mount=$1 path writable=" /tmp " mount
  shift
  echo "--read-only"
  echo "$tmp_mount"
  for mount in "$@"; do
    echo "--mount=type=volume,src=${mount%%:*},dst=${mount#*:},volume-nocopy"
    writable+="${mount#*:} "
  done
  for path in $(docker image inspect -f '{{range $path, $_ := .Config.Volumes}}{{$path}} {{end}}' "${client[0]}"); do
    [[ $writable == *" ${path%/} "* ]] || echo "--mount=type=volume,dst=$path,readonly"
  done
}

# The emptyDir volumes that charts mount for the entrypoint of image versions that copy certificates out of /tmp
legacy_dirs=(/etc/ssl/certs /usr/local/share/ca-certificates /app/nss)
legacy_empty_dirs() {
  local path
  for path in "${legacy_dirs[@]}"; do
    echo "$(empty_dir):$path"
  done
}

ca_mount="type=volume,src=$FIXTURES,volume-subpath=ca,dst=/tmp/cert,readonly"
kube_mount="type=volume,src=$FIXTURES,volume-subpath=kubernetes,dst=/var/run/secrets/kubernetes.io/serviceaccount,readonly"
other_kube_mount="type=volume,src=$FIXTURES,volume-subpath=kubernetes-other,dst=/var/run/secrets/kubernetes.io/serviceaccount,readonly"

echo "Reject the HTTPS server before its CA is imported"
run_client -e EXPECT_UNTRUSTED=1
echo "Trust a CA mounted under /tmp/cert"
run_client --mount "$ca_mount"
read -r -a read_only_args <<< "$(read_only_params ro)"
echo "Trust a mounted CA as an arbitrary UID on a read-only filesystem"
run_client "${read_only_args[@]}" --user 123456:0 --mount "$ca_mount"
echo "Trust the Kubernetes service account CA as an arbitrary UID on a read-only filesystem"
run_client "${read_only_args[@]}" --user 123456:0 --mount "$kube_mount"

mapfile -t k8s_args < <(k8s_read_only_params --tmpfs=/tmp)
echo "Trust a CA under /tmp/cert when only /tmp is writable, as UID and GID 12345"
output=$(run_client "${k8s_args[@]}" --user 12345:12345 --mount "$ca_mount" 2>&1) || fail "$output"
echo "$output"
# The Java images pick up the keystore through jssecacerts, with no JVM option that every JVM would print
grep -q 'Picked up JAVA_TOOL_OPTIONS' <<<"$output" && fail "the entrypoint set JAVA_TOOL_OPTIONS:\n$output"
echo "Trust a CA under /tmp/cert when only /tmp is writable, as root"
run_client "${k8s_args[@]}" --user 0:0 --mount "$ca_mount"
echo "Trust the Kubernetes service account CA when only /tmp is writable, as UID and GID 12345"
run_client "${k8s_args[@]}" --user 12345:12345 --mount "$kube_mount"

mapfile -t mounts < <(legacy_empty_dirs)
VOLUMES+=("${mounts[@]%%:*}")
mapfile -t legacy_args < <(k8s_read_only_params --tmpfs=/tmp "${mounts[@]}")
echo "Trust a CA under /tmp/cert with the emptyDir volumes of older charts at ${legacy_dirs[*]}"
run_client "${legacy_args[@]}" --user 12345:12345 --mount "$ca_mount"

mapfile -t mounts < <(legacy_empty_dirs)
VOLUMES+=("${mounts[@]%%:*}")
mapfile -t legacy_args < <(k8s_read_only_params --tmpfs=/tmp "${mounts[@]}")
echo "Keep the CA bundle of the image when an emptyDir volume hides /etc/ssl/certs and no CA is added"
# shellcheck disable=SC2016
docker run --rm --network none "${legacy_args[@]}" --user 12345:12345 "$IMAGE" \
  sh -c '[ "$(grep -c -e "-----BEGIN CERTIFICATE-----" /etc/ssl/certs/ca-certificates.crt)" -gt 100 ]' ||
  fail "/etc/ssl/certs/ca-certificates.crt lacks the CA bundle of the image under an emptyDir volume"

# A container restart keeps the emptyDir volumes of the Pod, so /tmp still holds the trust store of the previous start
tmp_volume=$(empty_dir)
VOLUMES+=("$tmp_volume")
mapfile -t restart_args < <(k8s_read_only_params "--mount=type=volume,src=$tmp_volume,dst=/tmp,volume-nocopy")
echo "Stop trusting a CA removed from /tmp/cert after a container restart, while the service account CA stays"
run_client "${restart_args[@]}" --user 12345:12345 --mount "$ca_mount" --mount "$other_kube_mount"
run_client "${restart_args[@]}" --user 12345:12345 --mount "$other_kube_mount" -e EXPECT_UNTRUSTED=1

tmp_volume=$(empty_dir)
VOLUMES+=("$tmp_volume")
mapfile -t mounts < <(legacy_empty_dirs)
VOLUMES+=("${mounts[@]%%:*}")
mapfile -t restart_args < <(k8s_read_only_params "--mount=type=volume,src=$tmp_volume,dst=/tmp,volume-nocopy" "${mounts[@]}")
echo "Stop trusting a CA removed from /tmp/cert after a container restart, with the emptyDir volumes of older charts"
run_client "${restart_args[@]}" --user 12345:12345 --mount "$ca_mount"
run_client "${restart_args[@]}" --user 12345:12345 -e EXPECT_UNTRUSTED=1

invalid_mount="type=volume,src=$FIXTURES,volume-subpath=invalid,dst=/tmp/cert,readonly"
echo "Start and trust the valid CA when other files under /tmp/cert hold no loadable certificate"
run_client "${k8s_args[@]}" --user 12345:12345 --mount "$invalid_mount"
echo "Stop the start on files under /tmp/cert that hold no loadable certificate with CA_LOAD_STRICT=true"
if output=$(docker run --rm --network none "${k8s_args[@]}" --user 12345:12345 --mount "$invalid_mount" \
    -e CA_LOAD_STRICT=true "$IMAGE" sh -c 'echo started' 2>&1); then
  fail "the container started with CA_LOAD_STRICT=true and invalid files under /tmp/cert:\n$output"
fi
for expected in 'broken.crt: no PEM certificate block' 'garbage.crt: its PEM certificate block is not an X.509' \
    'not-x509.crt: its PEM certificate block is not an X.509' \
    'truncated-and-valid.pem has a PEM certificate block that is not an X.509 certificate; loaded only its other blocks' \
    'extra-padding.crt: its PEM certificate block is not an X.509' 'Stopping: 5 certificate file(s)'; do
  grep -q -F "$expected" <<<"$output" || fail "the log lacks \"$expected\":\n$output"
done
grep -q 'started' <<<"$output" && fail "the command ran with CA_LOAD_STRICT=true:\n$output"
echo "CA_LOAD_STRICT=true stopped the start as expected"

echo "Report a file and a directory under /tmp/cert that the container user cannot read, and stop with CA_LOAD_STRICT=true"
if output=$(docker run --rm --network none --read-only --tmpfs /tmp --user 12345:12345 -e CA_LOAD_STRICT=true \
    --entrypoint bash "$IMAGE" -c \
    'mkdir -p /tmp/cert/hidden && cp /etc/ssl/certs/ca-certificates.crt /tmp/cert/unreadable.crt &&
     cp /etc/ssl/certs/ca-certificates.crt /tmp/cert/hidden/ca.crt &&
     chmod 000 /tmp/cert/unreadable.crt /tmp/cert/hidden && exec /usr/bin/entrypoint.sh echo started' 2>&1); then
  fail "the container started with CA_LOAD_STRICT=true and unreadable files under /tmp/cert:\n$output"
fi
for expected in 'Skipped /tmp/cert/unreadable.crt: cannot read the file as UID 12345' \
    'Cannot list the certificates under /tmp/cert as UID 12345' 'Stopping: 2 certificate file(s)'; do
  grep -q -F "$expected" <<<"$output" || fail "the log lacks \"$expected\":\n$output"
done

if [[ $client_dir == java-client ]]; then
  echo "Import into the Java keystore only the certificates of a mounted bundle that the image bundle lacks"
  output=$(docker run --rm --network "$NETWORK" -e "URL=$URL" "${k8s_args[@]}" --user 12345:12345 \
    --mount "type=volume,src=$FIXTURES,volume-subpath=ca,dst=/fixtures,readonly" --entrypoint bash "${client[@]}" -c \
    'mkdir -p /tmp/cert && cat /etc/ssl/certs/ca-certificates.crt /fixtures/ca.pem >/tmp/cert/bundle.pem &&
     exec /usr/bin/entrypoint.sh java /app/TlsClient.java' 2>&1) || fail "$output"
  grep -q -E 'imported 1 certificate\(s\); [0-9]{2,} more are in the p11-kit anchors already' <<<"$output" ||
    fail "the keystore build did not skip the certificates of the image bundle:\n$output"
fi
