#!/usr/bin/env bash

[[ ${LOG_ENTRYPOINT_COMMANDS,,} == "true" ]] && set -x

CURRENT_LOG_LEVEL="${IMAGE_LOG_LEVEL:-${LOG_LEVEL:-INFO}}"

log() {
  { local -; set +x; } 2>/dev/null
  # Numeric weight of each level; anything unknown is treated as INFO (2)
  local DEBUG=1 INFO=2 WARN=3 WARNING=3 ERROR=4
  local severity effective script_name _timestamp _nanos _millis msg_num lvl_num

  severity=${1:-INFO}; severity=${severity^^}
  [ $# -gt 0 ] && shift

  effective=${CURRENT_LOG_LEVEL^^}

  # Only plain names may reach eval, so a caller cannot inject code via $1
  [[ $severity  =~ ^[A-Z]+$ ]] || severity=INFO
  [[ $effective =~ ^[A-Z]+$ ]] || effective=INFO
  eval "msg_num=\${$severity:-2}; lvl_num=\${$effective:-2}"

  # Name of the outermost script, so that child scripts calling log() are labeled with their own name
  script_name="$(basename "${BASH_SOURCE[-1]:-$0}")"

  if [ "$msg_num" -ge "$lvl_num" ]; then
    # Milliseconds are cut out of the nanoseconds, as printf would treat a value like 098 as an invalid
    # octal number. BusyBox date does not support %N either, so fall back to .000 when it returns nothing usable
    _millis=000
    _nanos=$(date +%N)
    [[ $_nanos =~ ^[0-9]{3} ]] && _millis=${_nanos:0:3}
    _timestamp="$(date +%Y-%m-%dT%H:%M:%S).${_millis}"

    printf '[%s] [%s] [request_id=-] [tenant_id=-] [thread=-] [class=-] [%s] %s\n' \
      "${_timestamp}" "${severity}" "${script_name}" "$*" >&2
  fi
}

# log() is exported for child scripts (e.g. init scripts, image commands), so everything it relies on
# has to be exported as well, otherwise calling it in a child fails
export -f log
export CURRENT_LOG_LEVEL

# Logs every non-empty line read from stdin with the given level, so that command output keeps the log format
log_output() {
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] && log "$1" "$line"
  done
}

# Prints "<offset of the content> <length of the content>" of the DER element that starts at byte offset $2 of the
# hex string $1. Fails on a length form other than short or 1 to 3 length bytes, or when the tag or the length bytes
# run past the end of the string. The caller checks that the content fits in the string.
der_element() {
  local hex=$1 offset=$2 first count length=0 i
  (( (offset + 2) * 2 <= ${#hex} )) || return 1
  first=$((16#${hex:offset*2+2:2}))
  if (( first < 128 )); then
    echo "$((offset + 2)) $first"
    return 0
  fi
  count=$((first - 128))
  (( count >= 1 && count <= 3 && (offset + 2 + count) * 2 <= ${#hex} )) || return 1
  for ((i = 0; i < count; i++)); do
    length=$((length * 256 + 16#${hex:(offset+2+i)*2:2}))
  done
  echo "$((offset + 2 + count)) $length"
}

# Checks that the base64 text $1 is shaped as an X.509 certificate: a DER SEQUENCE that spans the whole decoded value
# and holds a tbsCertificate SEQUENCE, starting with a version or a serial number, followed by the signature algorithm.
# Neither OpenSSL nor any other parser is in every image, so this checks the structure only, not the content.
is_x509_certificate() {
  local base64_text='^([A-Za-z0-9+/]{4})*([A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$' text hex size start length tbs tbs_length
  # BusyBox and GNU base64 disagree on which malformed input fails, so the shape is checked before decoding
  text=${1//$'\n'/}
  [[ -n $text && $text =~ $base64_text ]] || return 1
  hex=$(printf '%s' "$text" | base64 -d 2>/dev/null | od -An -v -tx1 | tr -d ' \n'; exit "${PIPESTATUS[1]}") || return 1
  size=$(( ${#hex} / 2 ))
  [[ ${hex:0:2} == 30 ]] || return 1
  read -r start length < <(der_element "$hex" 0) || return 1
  (( start + length == size )) || return 1
  [[ ${hex:start*2:2} == 30 ]] || return 1
  read -r tbs tbs_length < <(der_element "$hex" "$start") || return 1
  (( tbs + tbs_length < size )) || return 1
  [[ ${hex:tbs*2:2} == a0 || ${hex:tbs*2:2} == 02 ]] || return 1
  [[ ${hex:(tbs+tbs_length)*2:2} == 30 ]]
}

# Appends each certificate block of the PEM file $1 to three arrays: the block, with CR and surrounding blanks
# stripped, to the array named $2, its base64 body on one line to the array named $3, and the file name to the array
# named $4. The blocks are passed in arrays rather than printed, because text printed for the caller has to be split
# into blocks again, and bash splits a here-string through a temporary file in /tmp, which may be read-only. Returns 10
# when the file holds no certificate block, 11 when one of its blocks is not a certificate and the others are
# appended, and 12 when no block of the file is a certificate.
extract_pem_certificates() {
  local file=$1 line body="" in_block=0 found=0 bad=0
  local -n pem_out=$2 body_out=$3 source_out=$4
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    if [ "$line" = "-----BEGIN CERTIFICATE-----" ]; then
      (( in_block )) && bad=$((bad + 1))
      in_block=1
      body=""
    elif (( in_block )) && [ "$line" = "-----END CERTIFICATE-----" ]; then
      in_block=0
      if is_x509_certificate "$body"; then
        pem_out+=("-----BEGIN CERTIFICATE-----"$'\n'"${body}-----END CERTIFICATE-----"$'\n')
        body_out+=("${body//$'\n'/}")
        source_out+=("$file")
        found=$((found + 1))
      else
        bad=$((bad + 1))
      fi
    elif (( in_block )); then
      body+="$line"$'\n'
    fi
  done <"$file"
  (( in_block )) && bad=$((bad + 1))
  (( bad == 0 )) || return $(( found > 0 ? 11 : 12 ))
  (( found > 0 )) || return 10
}

# Logs an ERROR about a CA certificate that this start cannot load, or a trust store it cannot write, and counts it in
# ca_problems, a local of load_certificates. load_certificates decides on CA_LOAD_STRICT once, from that count, so
# every ERROR it logs goes through here.
report_ca_problem() {
  ca_problems=$((ca_problems + 1))
  log ERROR "$*"
}

# Replaces the file $1 with a temporary file in the same directory that the command $2... writes, given its path as the
# last argument, so that a reader never sees the file half written. When the command fails, the temporary file is
# removed and the file $1 is left as it was.
replace_file() {
  local target=$1 tmp
  shift
  tmp=$(mktemp "${target}.XXXXXX" 2>/dev/null) || return 1
  if "$@" "$tmp" && chmod a+r "$tmp" && mv -f "$tmp" "$target"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# Copies the standard input to the file $1
copy_stdin_to() {
  cat >"$1"
}

# Writes the standard input to the file $1 through a temporary copy in the same directory
write_atomically() {
  replace_file "$1" copy_stdin_to
}

# Removes the file $1, written by an earlier start, and reports a problem when it is still there afterwards; $2 names
# what reads the file while it exists
remove_trust_file() {
  local file=$1 reader=$2 output
  output=$(rm -f "$file" 2>&1)
  if [[ -e $file || -L $file ]]; then
    report_ca_problem "Cannot remove ${file}, left by an earlier start, as UID $(id -u): ${output:-the file is still there}; ${reader} still reads it"
  fi
}

# Runs the keytool command $@ and logs its output with the DEBUG level. Where it fails, sets keytool_error, which the
# caller declares, to its "keytool error:" line, or to its last line when it printed none.
run_keytool() {
  local output rc
  output=$("$@" 2>&1) && rc=0 || rc=$?
  [ -z "$output" ] || printf '%s\n' "$output" | log_output DEBUG
  if [ "$rc" -ne 0 ]; then
    if [[ $output =~ (keytool error:[^$'\n']*) ]]; then
      keytool_error=${BASH_REMATCH[1]}
    else
      keytool_error=${output##*$'\n'}
      keytool_error=${keytool_error:-keytool exited with code ${rc}}
    fi
  fi
  return "$rc"
}

# Sets the password of the keystore $1, made by `trust extract` with the password changeit, to
# CERTIFICATE_FILE_PASSWORD, with the keytool $2
change_keystore_password() {
    local keystore=$1 keytool_bin=$2 pass=${CERTIFICATE_FILE_PASSWORD:-changeit}
    [ "$pass" = "changeit" ] && return 0
    chmod u+rw "$keystore" || return 1
    log DEBUG "Change the password of ${keystore}"
    run_keytool "$keytool_bin" -v -storepasswd -keystore "$keystore" -storepass changeit -new "$pass"
}

# Writes to the file $2 the Java keystore of the system trust anchors of p11-kit, with the keytool $1. trust extract
# writes the file read-only, and the owner gets write access back for keytool.
extract_anchor_keystore() {
    trust extract --overwrite --format=java-cacerts --filter=ca-anchors --purpose server-auth "$2" &&
      chmod u+w "$2" && change_keystore_password "$2" "$1"
}

# Writes to the file $5 a Java keystore of the system trust anchors of p11-kit and the certificates in the arrays
# named $2 (PEM blocks), $3 (their base64 bodies), and $4 (their files), with the keytool $1. A certificate that the
# anchors already hold is not imported again, because each import starts a JVM: a bundle mounted under /tmp/cert, such
# as the one cert-manager's trust-manager writes, then costs one import per private CA rather than one per CA. A
# certificate keytool rejects is reported and left out of the keystore. Fails when no keystore was written, with the
# reason in keytool_error.
build_java_keystore() {
    local keytool_bin=$1 out=$5 i added=0 known_count=0 line body alias
    local -n pem_blocks=$2 pem_bodies=$3 pem_sources=$4
    local -A known=()
    if ! extract_anchor_keystore "$keytool_bin" "$out"; then
      keytool_error=${keytool_error:-trust extract failed}
      return 1
    fi
    # The PEM copy of the anchors is the only scratch file, as p11-kit writes nowhere but a file
    if ! trust extract --overwrite --format=pem-bundle --filter=ca-anchors --purpose server-auth "${out}.pem"; then
      rm -f "${out}.pem"
      keytool_error="trust extract --format=pem-bundle failed"
      return 1
    fi
    while IFS= read -r line; do
      case $line in
        "-----BEGIN CERTIFICATE-----") body="" ;;
        "-----END CERTIFICATE-----") known[$body]=1 ;;
        *) body+=$line ;;
      esac
    done <"${out}.pem"
    rm -f "${out}.pem"
    for i in "${!pem_blocks[@]}"; do
      if [[ -n ${known[${pem_bodies[$i]}]:-} ]]; then
        known_count=$((known_count + 1))
        continue
      fi
      printf -v alias 'ca-trust-%03d' "$i"
      # keytool reads the certificate from the standard input when no -file is given
      if run_keytool "$keytool_bin" -importcert -noprompt -alias "$alias" -keystore "$out" \
          -storepass "${CERTIFICATE_FILE_PASSWORD:-changeit}" < <(printf '%s' "${pem_blocks[$i]}"); then
        added=$((added + 1))
      else
        report_ca_problem "keytool cannot import a certificate from ${pem_sources[$i]}; Java does not trust it: ${keytool_error}"
      fi
    done
    log INFO "Java keystore: imported ${added} certificate(s); ${known_count} more are in the p11-kit anchors already"
}

# Builds the trust store of this start under /tmp/ca-trust from the CA bundle of the image and the certificates in
# /tmp/cert and the service account directory. Nothing outside /tmp has to be writable. The store is rebuilt from
# scratch on every start, so a CA removed from /tmp/cert is no longer trusted after the container restarts. Returns 0
# when this start wrote the PEM bundle /tmp/ca-trust/ca-certificates.crt, which point_ca_variables then points the
# variables at.
#
# The Java images link JAVA_HOME/lib/security/jssecacerts to /tmp/ca-trust/java-cacerts; the JVM reads jssecacerts in
# place of cacerts when the file exists, so the keystore needs no JVM option.
#
# Deployments that still mount writable volumes at /etc/ssl/certs and /etc/ssl/certs/java get the same bundle and
# keystore copied there, for programs that read these paths directly. The bundle of the image is kept in
# /etc/ssl/certs/.image-ca-certificates.crt, so a restart that reuses the volume starts from the image bundle again.
#
# Each problem is logged as an ERROR and counted by report_ca_problem. With CA_LOAD_STRICT=true, any problem stops the
# start at the end of this function, before the command runs.
load_certificates() {
    local trust_dir=/tmp/ca-trust
    local bundle=/tmp/ca-trust/ca-certificates.crt keystore=/tmp/ca-trust/java-cacerts
    local system_bundle=/etc/ssl/certs/ca-certificates.crt
    local image_bundle_copy=/etc/ssl/certs/.image-ca-certificates.crt
    local kube_cert_dir=/var/run/secrets/kubernetes.io/serviceaccount
    local cacerts_path=${JAVA_CERTIFICATE_FILE_LOCATION:-/etc/ssl/certs/java/cacerts}
    local cert_dirs=() certs=() blocks=() bodies=() block_sources=() ca_problems=0 base="" cert rc line
    local bundle_written=false
    local keytool_bin="" java_keystore="" keytool_error="" java_trusts_none=false

    log INFO "Load the CA certificates from /tmp/cert and ${kube_cert_dir}..."

    [ -d /tmp/cert ] && cert_dirs+=(/tmp/cert)
    [ -d "$kube_cert_dir" ] && cert_dirs+=("$kube_cert_dir")
    # The directories are absolute, so every line that is not a path is an error message of find, such as a
    # subdirectory the container user cannot list
    if [ ${#cert_dirs[@]} -gt 0 ]; then
      while IFS= read -r line; do
        if [[ $line == /* ]]; then
          certs+=("$line")
        else
          report_ca_problem "Cannot list a certificate directory as UID $(id -u): ${line}"
        fi
      done < <(find "${cert_dirs[@]}" -type f \( -name '*.crt' -o -name '*.cer' -o -name '*.pem' \) 2>&1 | sort)
    fi
    for cert in "${certs[@]}"; do
      log DEBUG "Read certificates file: ${cert}"
      if [ ! -r "$cert" ]; then
        report_ca_problem "Skipped ${cert}: cannot read the file as UID $(id -u)"
        continue
      fi
      extract_pem_certificates "$cert" blocks bodies block_sources && rc=0 || rc=$?
      case $rc in
        0) ;;
        10) report_ca_problem "Skipped ${cert}: no PEM certificate block (-----BEGIN CERTIFICATE-----) found" ;;
        11) report_ca_problem "${cert} has a PEM certificate block that is not an X.509 certificate; loaded only its other blocks" ;;
        12) report_ca_problem "Skipped ${cert}: its PEM certificate block is not an X.509 certificate" ;;
        *) report_ca_problem "Skipped ${cert}: cannot read the file" ;;
      esac
    done

    # The bundle of the image: the copy saved before an earlier start overwrote it, the file itself, or, when a volume
    # mounted at /etc/ssl/certs hides it, the copy the image keeps under /app/volumes
    for cert in "$image_bundle_copy" "$system_bundle" /app/volumes/certs/ca-certificates.crt; do
      if [ -s "$cert" ]; then base=$cert; break; fi
    done
    [ -n "$base" ] || report_ca_problem "No CA bundle found in the image at ${system_bundle}; only the certificates from /tmp/cert are trusted"

    # A /tmp that survived a restart holds the files of the earlier start. Each is replaced by rename, so a reader never
    # sees a missing or partial file, and removed where this start does not write it.
    if [ ${#blocks[@]} -eq 0 ]; then
      remove_trust_file "$bundle" "a program configured with this path"
      log INFO "No CA certificates found in /tmp/cert or ${kube_cert_dir}; using the trust store of the image"
    elif mkdir -p "$trust_dir" 2>/dev/null &&
        { [ -n "$base" ] && cat "$base"; printf '%s' "${blocks[@]}"; } | write_atomically "$bundle"; then
      log INFO "Trust store ${bundle}: the image bundle and ${#blocks[@]} certificate(s) from /tmp/cert and ${kube_cert_dir}"
      bundle_written=true
    else
      report_ca_problem "Cannot write the trust store to ${trust_dir} as UID $(id -u), so the certificates from /tmp/cert and ${kube_cert_dir} are not trusted; make /tmp writable (an emptyDir volume in Kubernetes)"
      remove_trust_file "$bundle" "a program configured with this path"
      blocks=() bodies=() block_sources=()
    fi

    # Programs that read /etc/ssl/certs/ca-certificates.crt directly still see the bundle of this start where the path
    # is writable
    if [ -n "$base" ] && [ -w "$(dirname "$system_bundle")" ] && { [ ${#blocks[@]} -gt 0 ] || [ "$base" != "$system_bundle" ]; }; then
      if [ ${#blocks[@]} -gt 0 ] && [ "$base" != "$image_bundle_copy" ]; then
        write_atomically "$image_bundle_copy" <"$base" ||
          log WARN "Cannot save ${system_bundle} to ${image_bundle_copy}; after a restart that reuses the volume, removed CAs stay trusted in ${system_bundle}"
      fi
      if [ ${#blocks[@]} -gt 0 ]; then
        write_atomically "$system_bundle" <"$bundle"
      else
        write_atomically "$system_bundle" <"$base"
      fi || log WARN "Cannot update ${system_bundle}; programs that read it directly do not see the CA certificates of this start"
    fi

    # Java: the keystore is built when certificates were added, and when a volume mounted at /etc/ssl/certs hides the
    # keystore of the image. p11-kit reads the trust sources of the image. On Alpine that is the system bundle, which
    # the step above has rewritten where /etc/ssl/certs is writable, so there the added certificates are among the
    # anchors already.
    if [[ -n ${JAVA_HOME:-} && -x ${JAVA_HOME}/bin/keytool ]]; then
      keytool_bin=${JAVA_HOME}/bin/keytool
    else
      keytool_bin=$(command -v keytool) || keytool_bin=""
    fi
    if [ -n "$keytool_bin" ] && { [ ${#blocks[@]} -gt 0 ] || { [ ! -s "$cacerts_path" ] && [ ! -w "$(dirname "$cacerts_path")" ]; }; }; then
      if [[ ! -x /usr/bin/trust ]]; then
        report_ca_problem "Cannot build the Java keystore ${keystore}: /usr/bin/trust (p11-kit-trust) is missing"
      elif keytool_error="" && mkdir -p "$trust_dir" 2>/dev/null &&
          replace_file "$keystore" build_java_keystore "$keytool_bin" blocks bodies block_sources; then
        java_keystore=$keystore
      elif [ -s "$cacerts_path" ]; then
        report_ca_problem "Cannot build the Java keystore ${keystore} as UID $(id -u): ${keytool_error:-cannot write to ${trust_dir}}; Java uses ${cacerts_path}, without the certificates from /tmp/cert"
      else
        report_ca_problem "Cannot build the Java keystore ${keystore} as UID $(id -u): ${keytool_error:-cannot write to ${trust_dir}}; ${cacerts_path} is missing, so Java trusts no CA"
        java_trusts_none=true
      fi
    fi
    # The JVM reads the keystore through jssecacerts whenever it exists, so one this start did not build must go
    [ -n "$java_keystore" ] || remove_trust_file "$keystore" "Java, through \$JAVA_HOME/lib/security/jssecacerts,"

    # Programs that open JAVA_CERTIFICATE_FILE_LOCATION, or keytool -cacerts, see the same keystore where its directory
    # is writable, as with a volume mounted at /etc/ssl/certs/java
    if [ -n "$keytool_bin" ] && [[ -x /usr/bin/trust ]] && [[ -d $(dirname "${cacerts_path}") && -w $(dirname "${cacerts_path}") ]]; then
      keytool_error=""
      if [ -n "$java_keystore" ]; then
        write_atomically "$cacerts_path" <"$java_keystore"
      else
        replace_file "$cacerts_path" extract_anchor_keystore "$keytool_bin"
      fi && rc=0 || rc=$?
      if [ "$rc" -ne 0 ] && [ -z "$java_keystore" ] && [ ! -s "$cacerts_path" ]; then
        [ "$java_trusts_none" = true ] || report_ca_problem "Cannot write the Java keystore ${cacerts_path} as UID $(id -u): ${keytool_error:-trust extract failed}; no keystore is left, so Java trusts no CA"
      elif [ "$rc" -ne 0 ]; then
        log WARN "Cannot update ${cacerts_path}; programs that read it directly do not see the CA certificates of this start"
      fi
    fi

    if [ "$ca_problems" -gt 0 ] && [[ ${CA_LOAD_STRICT,,} == true ]]; then
      log ERROR "Stopping: CA_LOAD_STRICT=true and the ERROR lines above report ${ca_problems} problem(s) loading the CA certificates. Fix what they name, or unset CA_LOAD_STRICT to start without them"
      exit 1
    fi
    log INFO "Done"
    [ "$bundle_written" = true ]
}

# Points SSL_CERT_FILE, when it is empty, and every other exported variable whose value is the system bundle at the
# trust store /tmp/ca-trust/ca-certificates.crt. SSL_CERT_FILE covers OpenSSL, curl, Go, Python's ssl, and Node.js with
# NODE_USE_SYSTEM_CA; the other variables are those the image or the deployment points at the system bundle, such as
# REQUESTS_CA_BUNDLE, AWS_CA_BUNDLE, and PIP_CERT in the Python images. A variable set to another file is kept.
#
# Runs outside load_certificates and walks the names in its positional parameters rather than in a variable: a
# variable of a function on the call stack would hide an exported variable of the same name from the check and the
# export.
point_ca_variables() {
  set -- $(compgen -e)
  [ -n "${SSL_CERT_FILE:-}" ] || set -- "$@" SSL_CERT_FILE
  while [ $# -gt 0 ]; do
    if [[ ${!1} == /etc/ssl/certs/ca-certificates.crt || ( $1 == SSL_CERT_FILE && -z ${!1} ) ]]; then
      export "$1=/tmp/ca-trust/ca-certificates.crt"
      log INFO "Pointed $1 at /tmp/ca-trust/ca-certificates.crt"
    fi
    shift
  done
  [[ ${SSL_CERT_FILE} == /tmp/ca-trust/ca-certificates.crt ]] ||
    log INFO "SSL_CERT_FILE is set to ${SSL_CERT_FILE}; left unchanged"
}


create_user() {
    if ! whoami >/dev/null 2>&1; then
        log INFO "Current user is absent, create entry for it"
        cp /etc/passwd /app/nss/passwd
        if [ -w /app/nss/passwd ]; then
            echo "${USER_NAME:-appuser}:x:$(id -u):$(id -g):${USER_NAME:-appuser} user:${HOME}:/bin/sh" >> /app/nss/passwd
            log INFO "Created appuser"
            export LD_PRELOAD=libnss_wrapper.so:$LD_PRELOAD
            export NSS_WRAPPER_PASSWD=/app/nss/passwd
            export NSS_WRAPPER_GROUP=/etc/group
        else
            log WARN "Can't create ${USER_NAME:-appuser} entry in /app/nss/passwd for nss_wrapper"
        fi
    else
      log INFO "No need to create appuser"
    fi
}

restore_volumes_data() {
    [ -d /app/volumes/certs ] && [ -w /etc/ssl/certs ] && cp -Rn /app/volumes/certs/. /etc/ssl/certs
}

run_init_scripts() {
  if [ -d "/app/init.d" ]; then
    local scripts
    scripts=$(find /app/init.d/ -maxdepth 1 -type f -name '*.sh' | sort)
    if [ -n "$scripts" ]; then
        log INFO "Found init scripts in /app/init.d:"
        for f in $scripts; do log INFO "$(basename "$f")"; done

        for script in $scripts; do
            log INFO "Running init script $script"
            sh "$script" && exit_code=0 || exit_code=$?
            if [ "$exit_code" != "0" ]; then
                log ERROR "Script $script failed, exit code=$exit_code" && exit 127
            fi
            log INFO "Script $script completed successfully"
        done
        log INFO "All init scripts completed successfully"
    fi
  fi
}

rethrow_handler() {
    log DEBUG "Caught $1 sig in entrypoint"

    # To prevent 503\502 error on rollout new deployment
    # https://rtfm.co.ua/en/kubernetes-nginx-php-fpm-graceful-shutdown-and-502-errors/
    if [ "$1" = "SIGTERM" ]; then
        sleep "${SIGTERM_EXIT_DELAY:-10}"
    fi

    if kill -0 "$pid" 2>/dev/null; then
        log DEBUG "Rethrow $1 to subprocess: $pid"
        kill -"$1" "$pid"
    fi
}


log INFO "Base image version: $(cat /etc/base-image-release)"

# Load diag-bootstrap.sh (and diag-lib.sh) to make functions from profiler agent available
if [ -f /app/diag/diag-bootstrap.sh ]; then
  source /app/diag/diag-bootstrap.sh
  log INFO "/app/diag/diag-bootstrap.sh file was found. Diagnostic functions are enabled."
fi

log INFO "Run entrypoint.sh:"
restore_volumes_data
create_user
load_certificates && point_ca_variables

# See full current list in http://man7.org/linux/man-pages/man7/signal.7.html
export SIGNALS_TO_RETHROW="
SIGHUP
SIGINT
SIGQUIT
SIGILL
SIGABRT
SIGFPE
SIGSEGV
SIGPIPE
SIGALRM
SIGTERM
SIGUSR1
SIGUSR2
SIGCONT
SIGSTOP
SIGTSTP
SIGTTIN
SIGTTOU
SIGBUS
SIGPROF
SIGSYS
SIGTRAP
SIGURG
SIGVTALRM
SIGXCPU
SIGXFSZ
SIGSTKFLT
SIGIO
SIGPWR
SIGWINCH
"

# Java automatically picks up JAVA_TOOL_OPTIONS, so we don't need to pass it explicitly
if [[ -n $X_JAVA_ARGS ]]; then
  export JAVA_TOOL_OPTIONS="$X_JAVA_ARGS"
  log INFO "JAVA_TOOL_OPTIONS: $JAVA_TOOL_OPTIONS"
fi

if [[ "$1" != "bash" ]] && [[ "$1" != "sh" ]] ; then
# We don't want to mess with shell signal handling in terminal mode.
# Otherwise we need to rethrow signals to service to terminate it gracefully
# in case of need, while also executing post-mortem if available.
    log INFO "run init scripts"
    run_init_scripts
    # shellcheck disable=SC2064
    for sig in $SIGNALS_TO_RETHROW; do trap "rethrow_handler $sig" "$sig"; done
    log INFO "Run subcommand:" "$@"

    if [[ -f /etc/base-image-release && $(< /etc/base-image-release) == *java* ]]; then
      # we need to maintain backward compatibility (even though they had bugs) and replicate differences
      # shellcheck disable=SC2068
      $@ &
    else
      "$@" &
    fi
    pid=$!

    while true; do
        wait "$pid"
        retCode=$?
        # If wait returned >= 128, either wait was interrupted by a signal or the child
        # exited with that status (e.g. killed by signal). Only continue when the child
        # is still running (wait was interrupted); otherwise break with the real exit status.
        if [[ $retCode -ge 128 ]] && kill -0 "$pid" 2>/dev/null; then
            continue
        fi
        break
    done
    log INFO "Process ended with return code ${retCode}"

    # save crash dump for future analysis
    [ "$(type -t send_crash_dump)" = "function" ]  && send_crash_dump

    exit $retCode
else
    # shellcheck disable=SC2068
    log INFO "Run subcommand:" "$@"
    exec "$@"
fi
