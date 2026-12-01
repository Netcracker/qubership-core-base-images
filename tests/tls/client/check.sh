#!/usr/bin/env bash
# Connects to URL with a static Go binary and with curl. With EXPECT_UNTRUSTED=1, both must reject the server
# certificate as signed by an unknown CA.
set -eu

/app/tls-client

rc=0
curl -sS --noproxy '*' --max-time 5 -o /dev/null "$URL" || rc=$?
if [[ ${EXPECT_UNTRUSTED:-} == 1 ]]; then
  # 60: the peer certificate cannot be authenticated with the known CA certificates
  [[ $rc == 60 ]] || { echo "curl: expected exit code 60 for an untrusted CA, got $rc" >&2; exit 1; }
  echo "curl: rejected as expected"
else
  [[ $rc == 0 ]] || { echo "curl: exit code $rc" >&2; exit 1; }
  echo "curl: connection OK"
fi
