#!/usr/bin/env bash

# this test is applicable only on nginx container
[[ "$IMAGE" != *nginx* ]] && exit 0

set -xeu

docker run --rm "$IMAGE" ls /etc/nginx/base-image-conf/management-server.conf \
  || fail "management-server.conf is not shipped in /etc/nginx/base-image-conf"

container_id=$(docker run -d --rm -p "8080:8080" -p "8081:8081" -v "$SCRIPT_DIR/nginx.conf:/etc/nginx/nginx.conf:ro" "$IMAGE" nginx -g 'daemon off;')
trap 'docker kill "$container_id" 1>/dev/null 2>&1' EXIT RETURN

wait_for_container "$container_id" curl -sf --max-time 1 "http://localhost:8081/probes/live"

# probes are served on the management port
for path in /probes/live /probes/ready /health /actuator/health; do
  resp=$(curl -sf "http://localhost:8081$path") || fail "$path is not served on management port 8081"
  (echo "$resp" | grep -q '"status":"UP"') || fail "$path on 8081: expected {\"status\":\"UP\"}, got: $resp"
done

curl -sf "http://localhost:8080/" >/dev/null || fail "application server on 8080 does not respond"

# metrics are served on the management port, the hook runs before collect()
metrics=$(curl -sf "http://localhost:8081/prometheus") || fail "/prometheus is not served on management port 8081"
echo "$metrics" | grep -q 'nginx_http_requests_total{host="",status="200"}' || fail "requests counter is missing in /prometheus output"
echo "$metrics" | grep -q 'nginx_http_connections{state="active"}' || fail "prometheus_before_collect hook was not called"

# nothing else is served on the management port, and the application port does not expose metrics or probes
code=$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:8081/")
[[ "$code" == "404" ]] || fail "management port 8081 must return 404 for unknown paths, got $code"
for path in /prometheus /probes/live; do
  body=$(curl -s "http://localhost:8080$path")
  [[ "$body" == "app" ]] || fail "$path must not be served by the application server on 8080, got: $body"
done

if docker logs "$container_id" 2>&1 | grep -E '\[(error|alert|crit|emerg)\]'; then
  fail "nginx reported errors"
fi

docker kill "$container_id" 1>/dev/null 2>&1

# without the global `prometheus` object /prometheus returns 404 and probes still work
container_id=$(docker run -d --rm -p "8080:8080" -p "8081:8081" -v "$SCRIPT_DIR/nginx-no-metrics.conf:/etc/nginx/nginx.conf:ro" "$IMAGE" nginx -g 'daemon off;')

wait_for_container "$container_id" curl -sf --max-time 1 "http://localhost:8081/probes/ready"

code=$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:8081/prometheus")
[[ "$code" == "404" ]] || fail "/prometheus without prometheus initialised must return 404, got $code"

if docker logs "$container_id" 2>&1 | grep -E '\[(error|alert|crit|emerg)\]'; then
  fail "nginx reported errors"
fi
