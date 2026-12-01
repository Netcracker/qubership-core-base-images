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
# The same server under a host name that its certificate does not name
MISMATCH_URL=${URL/"$SERVER_NAME"/"$SERVER_NAME-alias"}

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
# A bundle of the test CA followed by 130 other CAs. It is larger than the pipe buffer, so bash would pass it as a
# here-string through a temporary file in /tmp.
mkdir "$CERTS_DIR/large"
cp "$CERTS_DIR/kubernetes/ca.crt" "$CERTS_DIR/large/ca.crt"
for i in $(seq 1 130); do
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj "/CN=tls-test-bulk-ca-$i" \
    -keyout /dev/null 2>/dev/null >>"$CERTS_DIR/large/ca.crt"
done
[[ $(wc -c <"$CERTS_DIR/large/ca.crt") -gt 65536 ]] || fail "the large bundle is not larger than 64 KiB"
# An X.509 version 1 CA, whose tbsCertificate starts with the serial number rather than the version
mkdir "$CERTS_DIR/v1"
if openssl req -help 2>&1 | grep -q -- -x509v1; then
  # OpenSSL 3.2 and later add extensions, and with them version 3, unless -x509v1 is given
  openssl req -x509 -x509v1 -newkey rsa:2048 -nodes -days 1 -subj "/CN=tls-test-v1-ca" \
    -keyout "$CERTS_DIR/v1-ca.key" -out "$CERTS_DIR/v1/ca.crt"
else
  openssl req -new -newkey rsa:2048 -nodes -subj "/CN=tls-test-v1-ca" -keyout "$CERTS_DIR/v1-ca.key" -out "$CERTS_DIR/v1-ca.csr"
  openssl x509 -req -days 1 -in "$CERTS_DIR/v1-ca.csr" -signkey "$CERTS_DIR/v1-ca.key" -out "$CERTS_DIR/v1/ca.crt"
fi
openssl x509 -noout -text -in "$CERTS_DIR/v1/ca.crt" | grep -q 'Version: 1 ' || fail "the v1 CA is not an X.509 v1 certificate"
# A CA whose DER outline is right and whose notBefore time is not a time, which keytool rejects
mkdir "$CERTS_DIR/keytool-rejects"
openssl x509 -in "$CERTS_DIR/kubernetes-other/ca.crt" -outform DER -out "$CERTS_DIR/bad-time.der"
time_offset=$(openssl asn1parse -inform DER -in "$CERTS_DIR/bad-time.der" | awk -F'[: =]+' '/UTCTIME/ { print $2 + $6; exit }')
printf 'X' | dd of="$CERTS_DIR/bad-time.der" bs=1 seek="$time_offset" conv=notrunc 2>/dev/null
{ echo "-----BEGIN CERTIFICATE-----"; openssl base64 <"$CERTS_DIR/bad-time.der"; echo "-----END CERTIFICATE-----"; } \
  >"$CERTS_DIR/keytool-rejects/ca.crt"

docker build --build-arg IMAGE="$IMAGE" -t "$SERVER_IMAGE" -f "$SCRIPT_DIR/server/Dockerfile" "$SCRIPT_DIR/server"
if [[ -n $client_dir ]]; then
  docker build --build-arg IMAGE="$IMAGE" -t "${client[0]}" -f "$SCRIPT_DIR/$client_dir/Dockerfile" "$SCRIPT_DIR/$client_dir"
fi

# Transfer fixtures to the daemon so the tests work with remote Docker contexts too.
docker volume create "$FIXTURES" >/dev/null
COPYFILE_DISABLE=1 tar -C "$CERTS_DIR" -cf - ca kubernetes kubernetes-other server invalid large v1 keytool-rejects |
  docker run --rm -i --network none --user 0 --entrypoint tar \
    --mount "type=volume,src=$FIXTURES,dst=/fixtures" "$IMAGE" -xf - -C /fixtures
docker network create --internal "$NETWORK" >/dev/null
# The alias is not in the subject alternative names of the server certificate
docker run -d --name "$SERVER_NAME" --network "$NETWORK" --network-alias "$SERVER_NAME-alias" \
  --mount "type=volume,src=$FIXTURES,volume-subpath=server,dst=/certs,readonly" \
  -e TLS_CERT=/certs/server.crt -e TLS_KEY=/certs/server.key -e TLS_ADDR=:8443 "$SERVER_IMAGE"

# Check readiness inside the isolated network. The client cases below always verify TLS.
wait_for_container "$SERVER_NAME" docker exec "$SERVER_NAME" \
  curl -sfk --noproxy '*' --max-time 1 https://127.0.0.1:8443/ -o /dev/null

run_client() {
  docker run --rm --network "$NETWORK" -e "URL=$URL" "$@" "${client[@]}"
}

# Starts the image with CA_LOAD_STRICT=true and the docker run arguments $2..., which end with the image and a command
# that prints "started". Fails unless the container exits with code 1 before the command runs and logs the line that
# stops the start for $1 problem(s). Leaves the log in output.
expect_strict_stop() {
  local problems=$1 rc=0
  shift
  output=$(docker run --rm --network none -e CA_LOAD_STRICT=true "$@" 2>&1) || rc=$?
  [[ $rc == 1 ]] || fail "expected exit code 1 with CA_LOAD_STRICT=true, got $rc:\n$output"
  grep -q -F "Stopping: CA_LOAD_STRICT=true and the ERROR lines above report $problems problem(s)" <<<"$output" ||
    fail "the log lacks the line that stops the start for $problems problem(s):\n$output"
  if grep -q -x 'started' <<<"$output"; then
    fail "the command ran with CA_LOAD_STRICT=true:\n$output"
  fi
}

# Starts the image without CA_LOAD_STRICT, with the docker run arguments $@, which end with the image and a command
# that prints "started". Fails unless the command runs. Leaves the log in output.
expect_start() {
  output=$(docker run --rm --network none "$@" 2>&1) || fail "the container failed:\n$output"
  grep -q -x 'started' <<<"$output" || fail "the command did not run:\n$output"
}

# Fails unless the log in output contains the text $1
expect_log() {
  grep -q -F -- "$1" <<<"$output" || fail "the log lacks \"$1\":\n$output"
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
# Prints "<volume>:<path>" for a new empty volume at each path $@, or at each of legacy_dirs without arguments
legacy_empty_dirs() {
  local path paths=("$@")
  [ $# -gt 0 ] || paths=("${legacy_dirs[@]}")
  for path in "${paths[@]}"; do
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

echo "Keep trusting the CAs of the image in the CA bundle when a CA is mounted under /tmp/cert"
# shellcheck disable=SC2016
output=$(docker run --rm --network none "${k8s_args[@]}" --user 12345:12345 --mount "$ca_mount" "$IMAGE" \
  sh -c 'echo "SSL_CERT_FILE=$SSL_CERT_FILE"; echo "certificates=$(grep -c -e "-----BEGIN CERTIFICATE-----" "$SSL_CERT_FILE")"' 2>&1) ||
  fail "$output"
expect_log 'SSL_CERT_FILE=/tmp/ca-trust/ca-certificates.crt'
[[ $(sed -n 's/^certificates=//p' <<<"$output") -gt 100 ]] ||
  fail "SSL_CERT_FILE holds 100 or fewer certificates, so it lacks the CA bundle of the image:\n$output"
if [[ $client_dir == java-client ]]; then
  echo "Keep trusting the CAs of the image in the JVM when a CA is mounted under /tmp/cert"
  output=$(docker run --rm --network none "${k8s_args[@]}" --user 12345:12345 --mount "$ca_mount" "${client[@]}" \
    java /app/TrustedIssuers.java 2>&1) || fail "$output"
  expect_log 'CN=tls-test-ca'
  [[ $(grep -v -c '^\[' <<<"$output") -gt 100 ]] ||
    fail "the JVM trusts 100 or fewer CAs with a CA mounted, so it lacks the CAs of the image:\n$output"
fi

echo "Point every variable the image or the deployment sets to the system bundle at the trust store, and keep the others"
image_vars=$(docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$IMAGE" |
  sed -n 's|=/etc/ssl/certs/ca-certificates.crt$||p' | grep -v -x 'REQUESTS_CA_BUNDLE' || true)
# bundle, cert, and line share their names with local variables of load_certificates, and var with the loop variable
# that walked the exported variables in an earlier version
deployment_vars=(GIT_SSL_CAINFO bundle cert line var)
env_args=(-e REQUESTS_CA_BUNDLE=/custom.pem)
for var in "${deployment_vars[@]}"; do
  env_args+=(-e "$var=/etc/ssl/certs/ca-certificates.crt")
done
output=$(docker run --rm --network none "${k8s_args[@]}" --user 12345:12345 --mount "$ca_mount" "${env_args[@]}" \
  "$IMAGE" env 2>&1) ||
  fail "$output"
for var in SSL_CERT_FILE "${deployment_vars[@]}" $image_vars; do
  grep -q -x -F "$var=/tmp/ca-trust/ca-certificates.crt" <<<"$output" ||
    fail "$var does not point at /tmp/ca-trust/ca-certificates.crt:\n$output"
done
expect_log 'REQUESTS_CA_BUNDLE=/custom.pem'
output=$(docker run --rm --network none "${k8s_args[@]}" --user 12345:12345 --mount "$ca_mount" \
  -e SSL_CERT_FILE=/custom.pem "$IMAGE" env 2>&1) || fail "$output"
expect_log 'SSL_CERT_FILE=/custom.pem'

echo "Trust an X.509 version 1 CA mounted under /tmp/cert"
# shellcheck disable=SC2016
output=$(docker run --rm --network none "${k8s_args[@]}" --user 12345:12345 \
  --mount "type=volume,src=$FIXTURES,volume-subpath=v1,dst=/tmp/cert,readonly" "$IMAGE" sh -c 'cat "$SSL_CERT_FILE"' 2>&1) ||
  fail "$output"
expect_log "$(sed -n 2p "$CERTS_DIR/v1/ca.crt")"
if grep -q '\[ERROR\]' <<<"$output"; then
  fail "the entrypoint reported an X.509 version 1 CA as an error:\n$output"
fi

echo "Fail the check for an untrusted CA when the server certificate fails for another reason: a host name it does not name"
# What Go, curl, Java, Python, and Node.js print for a server certificate that does not name the host
host_name_mismatch="certificate is valid for|no alternative certificate subject name matches|No subject alternative|Hostname mismatch|ERR_TLS_CERT_ALTNAME_INVALID"
client_variants=(--)
[[ $client_dir == client ]] && client_variants=(go curl)
for variant in "${client_variants[@]}"; do
  variant_args=()
  [[ $variant == -- ]] || variant_args=(-e "TLS_CLIENTS=$variant")
  if output=$(run_client --mount "$ca_mount" -e "URL=$MISMATCH_URL" -e EXPECT_UNTRUSTED=1 "${variant_args[@]}" 2>&1); then
    fail "${variant_args[*]} accepted a host name mismatch as the rejection of an untrusted CA:\n$output"
  fi
  # The client must have reached the server and rejected it for the host name, not failed for another reason
  grep -q -E "$host_name_mismatch" <<<"$output" ||
    fail "${variant_args[*]} failed without reporting a host name mismatch:\n$output"
done

# The trust store cannot be written where /tmp is read-only. A bundle larger than the pipe buffer must not make the
# entrypoint lose its certificates silently.
mapfile -t read_only_tmp_args < <(k8s_read_only_params --mount=type=volume,dst=/tmp,readonly)
for subpath in kubernetes large; do
  mount="type=volume,src=$FIXTURES,volume-subpath=$subpath,dst=/var/run/secrets/kubernetes.io/serviceaccount,readonly"
  echo "Report the CA from the service account directory that cannot be trusted when /tmp is read-only, with the $subpath bundle"
  expect_start "${read_only_tmp_args[@]}" --user 12345:12345 --mount "$mount" "$IMAGE" sh -c 'env; echo started'
  expect_log 'Cannot write the trust store to /tmp/ca-trust as UID 12345'
  # No variable may point at the trust store that this start could not write
  if grep -q -F '=/tmp/ca-trust/ca-certificates.crt' <<<"$output"; then
    fail "a variable points at the trust store that was not written:\n$output"
  fi
  echo "Stop the start when /tmp is read-only with CA_LOAD_STRICT=true, with the $subpath bundle"
  expect_strict_stop 1 "${read_only_tmp_args[@]}" --user 12345:12345 --mount "$mount" "$IMAGE" sh -c 'echo started'
done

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
if [[ $client_dir == java-client ]]; then
  echo "Keep the CAs of the image in the JVM when an emptyDir volume hides the Java keystore of the image and no CA is added"
  output=$(docker run --rm --network none "${legacy_args[@]}" --user 12345:12345 "${client[@]}" \
    java /app/TrustedIssuers.java 2>&1) || fail "$output"
  [[ $(grep -v -c '^\[' <<<"$output") -gt 100 ]] ||
    fail "the JVM trusts 100 or fewer CAs when an emptyDir volume hides /etc/ssl/certs:\n$output"
fi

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

if [[ $client_dir == java-client ]]; then
  # Charts for the Java images mount /etc/ssl/certs/java, where keytool -cacerts and javax.net.ssl.trustStore read
  tmp_volume=$(empty_dir)
  VOLUMES+=("$tmp_volume")
  mapfile -t mounts < <(legacy_empty_dirs /etc/ssl/certs/java /usr/local/share/ca-certificates /app/nss)
  VOLUMES+=("${mounts[@]%%:*}")
  mapfile -t restart_args < <(k8s_read_only_params "--mount=type=volume,src=$tmp_volume,dst=/tmp,volume-nocopy" "${mounts[@]}")
  echo "Remove a CA removed from /tmp/cert from the keystore at JAVA_CERTIFICATE_FILE_LOCATION after a container restart"
  output=$(docker run --rm --network none "${restart_args[@]}" --user 12345:12345 --mount "$ca_mount" "${client[@]}" \
    keytool -list -v -cacerts -storepass changeit 2>&1) || fail "$output"
  expect_log 'Owner: CN=tls-test-ca'
  output=$(docker run --rm --network none "${restart_args[@]}" --user 12345:12345 "${client[@]}" \
    keytool -list -v -cacerts -storepass changeit 2>&1) || fail "$output"
  if grep -q -F 'Owner: CN=tls-test-ca' <<<"$output"; then
    fail "keytool -cacerts still lists the CA removed from /tmp/cert after a restart:\n$output"
  fi
fi

# A /tmp shared with a container of another UID keeps the files of that container's start, which this start cannot
# remove: /tmp/ca-trust belongs to the first UID and only its owner can write to it
tmp_volume=$(empty_dir)
VOLUMES+=("$tmp_volume")
mapfile -t shared_args < <(k8s_read_only_params "--mount=type=volume,src=$tmp_volume,dst=/tmp,volume-nocopy")
expect_start "${shared_args[@]}" --user 12345:12345 --mount "$ca_mount" "$IMAGE" sh -c 'echo started'
echo "Report a file under /tmp/ca-trust that an earlier start of another UID left and this start cannot remove"
expect_start "${shared_args[@]}" --user 23456:23456 "$IMAGE" sh -c 'echo started'
expect_log 'Cannot remove /tmp/ca-trust/ca-certificates.crt, left by an earlier start, as UID 23456'
stale_files=1
if [[ $client_dir == java-client ]]; then
  expect_log 'Cannot remove /tmp/ca-trust/java-cacerts, left by an earlier start, as UID 23456'
  stale_files=2
fi
echo "Stop the start on files under /tmp/ca-trust that it cannot remove with CA_LOAD_STRICT=true"
expect_strict_stop "$stale_files" "${shared_args[@]}" --user 23456:23456 "$IMAGE" sh -c 'echo started'

if [[ $client_dir == java-client ]]; then
  java_volume=$(empty_dir)
  VOLUMES+=("$java_volume")
  mapfile -t java_dir_args < <(k8s_read_only_params --tmpfs=/tmp "$java_volume:/etc/ssl/certs/java")
  expect_start "${java_dir_args[@]}" --user 12345:12345 --mount "$ca_mount" "$IMAGE" sh -c 'echo started'
  echo "Keep the keystore at JAVA_CERTIFICATE_FILE_LOCATION when this start fails to rewrite it"
  # keytool refuses a keystore password shorter than 6 characters, so both the keystore and its copy fail
  output=$(docker run --rm --network none "${java_dir_args[@]}" --user 12345:12345 --mount "$ca_mount" \
    -e CERTIFICATE_FILE_PASSWORD=abc "$IMAGE" keytool -list -v -keystore /etc/ssl/certs/java/cacerts \
    -storepass changeit 2>&1) || fail "$output"
  expect_log 'Cannot update /etc/ssl/certs/java/cacerts'
  expect_log 'Owner: CN=tls-test-ca'

  java_volume=$(empty_dir)
  VOLUMES+=("$java_volume")
  mapfile -t java_dir_args < <(k8s_read_only_params --tmpfs=/tmp "$java_volume:/etc/ssl/certs/java")
  echo "Report a Java keystore at JAVA_CERTIFICATE_FILE_LOCATION that cannot be written when no other keystore exists"
  expect_start "${java_dir_args[@]}" --user 12345:12345 -e CERTIFICATE_FILE_PASSWORD=abc "$IMAGE" sh -c 'echo started'
  expect_log 'Cannot update /etc/ssl/certs/java/cacerts: keytool error:'
  expect_log 'Java has no keystore: /tmp/ca-trust/java-cacerts was not built and /etc/ssl/certs/java/cacerts is missing'
  echo "Stop the start on a Java keystore that cannot be written with CA_LOAD_STRICT=true"
  expect_strict_stop 1 "${java_dir_args[@]}" --user 12345:12345 -e CERTIFICATE_FILE_PASSWORD=abc "$IMAGE" sh -c 'echo started'
  echo "Report the failed keystore build and a Java left with no keystore, with a CA mounted"
  expect_strict_stop 2 "${java_dir_args[@]}" --user 12345:12345 --mount "$ca_mount" -e CERTIFICATE_FILE_PASSWORD=abc "$IMAGE" \
    sh -c 'echo started'
  expect_log 'Cannot build the Java keystore /tmp/ca-trust/java-cacerts as UID 12345: keytool error:'
  expect_log 'Java has no keystore: /tmp/ca-trust/java-cacerts was not built and /etc/ssl/certs/java/cacerts is missing'

  java_volume=$(empty_dir)
  VOLUMES+=("$java_volume")
  echo "Report a Java left with no keystore without /usr/bin/trust, when a volume hides the keystore of the image"
  expect_strict_stop 1 --tmpfs /tmp --user 0 --mount "type=volume,src=$java_volume,dst=/etc/ssl/certs/java,volume-nocopy" \
    --entrypoint bash "$IMAGE" -c 'rm /usr/bin/trust && exec /usr/bin/entrypoint.sh echo started'
  expect_log 'Java has no keystore'
fi

invalid_mount="type=volume,src=$FIXTURES,volume-subpath=invalid,dst=/tmp/cert,readonly"
echo "Start and trust the valid CA when other files under /tmp/cert hold no loadable certificate"
run_client "${k8s_args[@]}" --user 12345:12345 --mount "$invalid_mount"
echo "Stop the start on files under /tmp/cert that hold no loadable certificate with CA_LOAD_STRICT=true"
expect_strict_stop 5 "${k8s_args[@]}" --user 12345:12345 --mount "$invalid_mount" "$IMAGE" sh -c 'echo started'
for expected in 'broken.crt: no PEM certificate block' 'garbage.crt: its PEM certificate block is not an X.509' \
    'not-x509.crt: its PEM certificate block is not an X.509' \
    'truncated-and-valid.pem has a PEM certificate block that is not an X.509 certificate; loaded only its other blocks' \
    'extra-padding.crt: its PEM certificate block is not an X.509'; do
  expect_log "$expected"
done

echo "Report a file and a directory under /tmp/cert that the container user cannot read, and stop with CA_LOAD_STRICT=true"
expect_strict_stop 2 --read-only --tmpfs /tmp --user 12345:12345 --entrypoint bash "$IMAGE" -c \
  'mkdir -p /tmp/cert/hidden && cp /etc/ssl/certs/ca-certificates.crt /tmp/cert/unreadable.crt &&
   cp /etc/ssl/certs/ca-certificates.crt /tmp/cert/hidden/ca.crt &&
   chmod 000 /tmp/cert/unreadable.crt /tmp/cert/hidden && exec /usr/bin/entrypoint.sh echo started'
expect_log 'Skipped /tmp/cert/unreadable.crt: cannot read the file as UID 12345'
# BusyBox find prints the path bare, and GNU find puts it in quotes.
expect_log 'Cannot list a certificate directory as UID 12345: find: '
expect_log '/tmp/cert/hidden'

echo "Stop the start on an image with no CA bundle with CA_LOAD_STRICT=true"
expect_strict_stop 1 --tmpfs /tmp --user 0 --entrypoint bash "$IMAGE" -c \
  'rm -f /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/.image-ca-certificates.crt /app/volumes/certs/ca-certificates.crt &&
   exec /usr/bin/entrypoint.sh echo started'
expect_log 'No CA bundle found in the image at /etc/ssl/certs/ca-certificates.crt'

if [[ $client_dir == java-client ]]; then
  echo "Import into the Java keystore only the certificates of a mounted bundle that the image bundle lacks"
  output=$(docker run --rm --network "$NETWORK" -e "URL=$URL" "${k8s_args[@]}" --user 12345:12345 \
    --mount "type=volume,src=$FIXTURES,volume-subpath=ca,dst=/fixtures,readonly" --entrypoint bash "${client[@]}" -c \
    'mkdir -p /tmp/cert && cat /etc/ssl/certs/ca-certificates.crt /fixtures/ca.pem >/tmp/cert/bundle.pem &&
     exec /usr/bin/entrypoint.sh java /app/TlsClient.java' 2>&1) || fail "$output"
  grep -q -E 'imported 1 certificate\(s\); [0-9]{2,} more are in the p11-kit anchors already' <<<"$output" ||
    fail "the keystore build did not skip the certificates of the image bundle:\n$output"

  keytool_rejects_mount="type=volume,src=$FIXTURES,volume-subpath=keytool-rejects,dst=/tmp/cert,readonly"
  echo "Report the reason keytool gives for a certificate it rejects"
  expect_start "${k8s_args[@]}" --user 12345:12345 --mount "$keytool_rejects_mount" "$IMAGE" sh -c 'echo started'
  expect_log 'keytool cannot import a certificate from /tmp/cert/ca.crt; Java does not trust it: keytool error:'
  echo "Stop the start on a certificate keytool rejects with CA_LOAD_STRICT=true"
  expect_strict_stop 1 "${k8s_args[@]}" --user 12345:12345 --mount "$keytool_rejects_mount" "$IMAGE" sh -c 'echo started'
  echo "Stop the start when the Java keystore cannot be built with CA_LOAD_STRICT=true"
  expect_strict_stop 1 --tmpfs /tmp --user 0 --mount "$ca_mount" --entrypoint bash "$IMAGE" -c \
    'rm /usr/bin/trust && exec /usr/bin/entrypoint.sh echo started'
  expect_log 'Cannot build the Java keystore /tmp/ca-trust/java-cacerts: /usr/bin/trust (p11-kit-trust) is missing'
fi
