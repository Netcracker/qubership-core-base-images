#!/usr/bin/env bash
# Connects to URL with a static Go binary and with curl, or with the clients TLS_CLIENTS names ("go", "curl"). With
# EXPECT_UNTRUSTED=1, each must reject the server certificate as signed by an unknown CA.
set -eu

for client in ${TLS_CLIENTS:-go curl}; do
  case $client in
    go)
      /app/tls-client
      ;;
    curl)
      rc=0
      error=$(curl -sS --noproxy '*' --max-time 5 -o /dev/null "$URL" 2>&1) || rc=$?
      if [[ ${EXPECT_UNTRUSTED:-} == 1 ]]; then
        # Exit code 60 covers every failed verification of the server certificate, a host name mismatch and an
        # expired certificate included, so the reason OpenSSL gives decides
        if [[ $rc != 60 || ! $error =~ 'unable to get local issuer certificate'|'self-signed certificate in certificate chain'|'self signed certificate in certificate chain' ]]; then
          echo "curl: expected an unknown CA, got exit code $rc: $error" >&2
          exit 1
        fi
        echo "curl: rejected as expected: $error"
      else
        [[ $rc == 0 ]] || { echo "curl: exit code $rc: $error" >&2; exit 1; }
        echo "curl: connection OK"
      fi
      ;;
    *)
      echo "Unknown client in TLS_CLIENTS: $client; expected go or curl" >&2
      exit 1
      ;;
  esac
done
