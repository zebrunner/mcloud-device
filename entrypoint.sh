#!/bin/bash

# shellcheck source=util/debug.sh
. /opt/zebrunner/util/debug.sh
# shellcheck source=util/logger.sh
. /opt/zebrunner/util/logger.sh

# the first log line: the image, its version and the device (CONVENTIONS.md#terminal-output)
loggerBanner mcloud-device "${IMAGE_VERSION:-dev}" "${PLATFORM_NAME:--}" "udid ${DEVICE_UDID:--}"

#### Stop
# docker stop sends SIGTERM to the entrypoint, PID 1 of the container: without a handler PID 1 ignores it and docker
# kills the container after its stop timeout. Until STF starts (then STF gets the signal, see Start STF) the entrypoint
# stops its background processes and exits with 0: the container is stopped on purpose

# stopBeforeStf: the handler of SIGTERM and SIGINT before the start of STF
# it is called by the trap
# shellcheck disable=SC2329
stopBeforeStf() {
  logger "WARN" "Stopped before the start of STF. Exiting!"
  # the PIDs of the background processes, one per word
  # shellcheck disable=SC2046
  kill $(jobs -p) 2> /dev/null
  exit 0
}
trap stopBeforeStf TERM INT

#### Functions

# pause <seconds>: sleeps in the background: bash runs the handler of a signal after the foreground command only, so
# a wait for a background process lets a stop end the pause at once
pause() {
  sleep "$1" &
  wait $!
}

# configError <message>: logs an invalid setting, the entrypoint exits after the validation of all of them
configError() {
  logger "ERROR" "$1"
  isConfigValid=0
}

# parseTcpUrl <url>: sets urlHost and urlPort of tcp://<host>:<port>, fails for another format
parseTcpUrl() {
  [[ "$1" =~ ^tcp://([^:/]+):([0-9]+)/?$ ]] || return 1
  urlHost="${BASH_REMATCH[1]}"
  urlPort="${BASH_REMATCH[2]}"
}

# isTcpReachable <host> <port>: the port accepts a TCP connection within 10 seconds
# (not the connect-timeout option of socat: socat 1.7 exits with 0 with it when the connection is refused);
# in the background like pause
isTcpReachable() {
  timeout 10 socat -u OPEN:/dev/null "TCP:$1:$2" > /dev/null 2>&1 &
  wait $!
}

# untraced <command...>: runs a command that reads the secrets without the trace of VERBOSE=true (set -x)
untraced() {
  { set +x; } 2> /dev/null
  "$@"
  local status=$?
  [[ "$VERBOSE" == "true" ]] && set -x
  return "$status"
}

# validateSecrets: the required variables (requiredVars, stfEndpoints), the node token and the CURVE keys, run untraced
# (secrets); the errors do not show the values
# it is called by untraced
# shellcheck disable=SC2329
validateSecrets() {
  for var in "${requiredVars[@]}" "${stfEndpoints[@]}"; do
    if [[ -z "${!var}" ]]; then
      configError "${var} is required but empty or unset."
    fi
  done
  if [[ -n "$STF_NODE_TOKEN" && ! "$STF_NODE_TOKEN" =~ $nodeTokenPattern ]]; then
    configError "STF_NODE_TOKEN must be a node token mcn1.<label>.<secret> (./zebrunner.sh join of mcloud-agent)."
  fi
  for var in STF_ZMQ_CURVE_SERVER_PUBLIC_KEY STF_ZMQ_CURVE_SECRET_KEY; do
    if [[ -n "${!var}" && ! "${!var}" =~ ^[0-9a-fA-F]{64}$ ]]; then
      configError "${var} must be a key of 64 hex characters (stf curve-keygen)."
    fi
  done
}

# isWdaUp: WebDriverAgent answers its status
isWdaUp() {
  curl -sf --max-time 5 -o /dev/null "$wdaStatusUrl"
}

#### Preparation steps
# Case-insensitive values
PLATFORM_NAME="${PLATFORM_NAME,,}"
PUBLIC_IP_PROTOCOL="${PUBLIC_IP_PROTOCOL,,}"
WIRELESS="${WIRELESS,,}"
# The provider of Android reads STF_PROVIDER_HOST as its --host option, the public address is its default
export STF_PROVIDER_HOST="${STF_PROVIDER_HOST:-$STF_PROVIDER_PUBLIC_IP}"
# The adb connect URL of the remote debug: REMOTE_CONNECT_HOST (e.g. the adb relay of the MCloud server for the device
# hosts of a private LAN), STF_PROVIDER_HOST by default. Not an STF_PROVIDER_* name: the provider would read it as its option
connectUrlPattern="${REMOTE_CONNECT_HOST:-$STF_PROVIDER_HOST}:<%= publicPort %>"
wdaStatusUrl="http://${WDA_HOST}:${WDA_PORT}/status"
# The usbmuxd socket of /var/run/usbmuxd (a symlink to it, see Dockerfile)
usbmuxdSocket="/tmp/usbmuxd/usbmuxd"
# The container filesystem survives the restarts, the file counts the restarts asked for unreachable STF services
stfRestartsFile="/tmp/zebrunner/stf-services-restarts"

#### Validate configuration
# A wrong configuration can't be fixed by a restart, so exit with 0
isConfigValid=1
if [[ ! "$PLATFORM_NAME" =~ ^(android|ios)$ ]]; then
  configError "PLATFORM_NAME must be android or ios, but it is '${PLATFORM_NAME}'."
fi
if [[ ! "$PUBLIC_IP_PROTOCOL" =~ ^(http|https)$ ]]; then
  configError "PUBLIC_IP_PROTOCOL must be http or https, but it is '${PUBLIC_IP_PROTOCOL}'."
fi
if [[ ! "$WIRELESS" =~ ^(true|false)$ ]]; then
  configError "WIRELESS must be true or false, but it is '${WIRELESS}'."
fi
if [[ -n "$MCLOUD_CA_PEM" && "$MCLOUD_CA_PEM" != *"-----BEGIN CERTIFICATE-----"* ]]; then
  configError "MCLOUD_CA_PEM must be certificates in PEM, the ones of MCloud to trust."
fi
# the pins of curl (base64 of the SHA-256 of the public key), separated by ';' or ',', with or without sha256//
pinPattern='(sha256//)?[A-Za-z0-9+/]{43}='
if [[ -n "$MCLOUD_TLS_PIN" && ! "$MCLOUD_TLS_PIN" =~ ^${pinPattern}([;,]\ *${pinPattern})*$ ]]; then
  configError "MCLOUD_TLS_PIN must be pins of the TLS key of MCloud (base64 SHA-256, as curl --pinnedpubkey takes them)."
fi

# the node token (the device binding and the storage) and the CURVE keys of ZeroMQ are read by STF itself, the provider
# and its device processes inherit them: the values are neither logged nor traced
requiredVars=(STF_PROVIDER_PUBLIC_IP STF_NODE_TOKEN STF_ZMQ_CURVE_SERVER_PUBLIC_KEY STF_ZMQ_CURVE_SECRET_KEY)
# the node token of mcloud-agent ./zebrunner.sh join (zebrunner/stf lib/util/zebrunner-nodes.ts): the secret is 32 bytes
# in base64url
nodeTokenPattern='^mcn1\.[a-z0-9][a-z0-9-]{0,39}\.[A-Za-z0-9_-]{43}$'

# the STF services of tcp://<host>:<port>, they are awaited before the start: the PUSH and the SUB of the triproxy of the
# devices only. The dealers are options of stf ios-device it does not connect to, and MCloud does not publish them (STF
# refuses the keys of the nodes there): they are required and checked, never awaited
stfServices=(STF_PROVIDER_CONNECT_PUSH STF_PROVIDER_CONNECT_SUB)
stfEndpoints=("${stfServices[@]}")
if [[ "$PLATFORM_NAME" == "ios" ]]; then
  requiredVars+=(DEVICE_UDID STF_PROVIDER_NAME)
  stfEndpoints+=(STF_PROVIDER_CONNECT_APP_DEALER STF_PROVIDER_CONNECT_DEV_DEALER)
fi
untraced validateSecrets
for var in "${stfEndpoints[@]}"; do
  if [[ -n "${!var}" ]] && ! parseTcpUrl "${!var}"; then
    configError "${var} must be tcp://<host>:<port>, but it is '${!var}'."
  fi
done

for var in PUBLIC_IP_PORT BROADCAST_PORT STF_SERVICES_WAIT_TIMEOUT STF_SERVICES_WAIT_RETRY STF_SERVICES_WAIT_RESTARTS \
  STF_PROVIDER_ADB_PORT STF_PROVIDER_MIN_PORT STF_PROVIDER_MAX_PORT STF_PROVIDER_BOOT_COMPLETE_TIMEOUT \
  STF_PROVIDER_GROUP_TIMEOUT STF_PROVIDER_HEARTBEAT_INTERVAL STF_PROVIDER_SCREEN_JPEG_QUALITY \
  STF_PROVIDER_SCREEN_PING_INTERVAL STF_PROVIDER_VNC_PORT WDA_PORT MJPEG_PORT WDA_WAIT_TIMEOUT \
  USBMUXD_SOCKET_TIMEOUT USBMUXD_SOCKET_PERIOD; do
  if [[ ! "${!var}" =~ ^[0-9]+$ ]]; then
    configError "${var} must be a non-negative integer, but it is '${!var}'."
  fi
done
if [[ "$STF_PROVIDER_MIN_PORT" =~ ^[0-9]+$ && "$STF_PROVIDER_MAX_PORT" =~ ^[0-9]+$ ]] &&
  ((STF_PROVIDER_MIN_PORT > STF_PROVIDER_MAX_PORT)); then
  configError "STF_PROVIDER_MIN_PORT (${STF_PROVIDER_MIN_PORT}) must not be greater than STF_PROVIDER_MAX_PORT (${STF_PROVIDER_MAX_PORT})."
fi
# Android: the fixed adb connect port of the device, the provider reads it as --connect-port; iOS ignores it
if [[ "$PLATFORM_NAME" == "android" && -n "$STF_PROVIDER_CONNECT_PORT" ]]; then
  if [[ ! "$STF_PROVIDER_CONNECT_PORT" =~ ^[1-9][0-9]{3,4}$ ]] ||
    ((STF_PROVIDER_CONNECT_PORT < 1024 || STF_PROVIDER_CONNECT_PORT > 65535)); then
    configError "STF_PROVIDER_CONNECT_PORT must be a port 1024-65535, but it is '${STF_PROVIDER_CONNECT_PORT}'."
  fi
fi
if [[ -n "$REMOTE_CONNECT_HOST" && ! "$REMOTE_CONNECT_HOST" =~ ^[^:/[:space:]]+$ ]]; then
  configError "REMOTE_CONNECT_HOST must be a host name or address without a scheme and a port, but it is '${REMOTE_CONNECT_HOST}'."
fi
if [[ "$PLATFORM_NAME" == "ios" && "$WIRELESS" != "true" && ! "$USBMUXD_SOCKET_ADDRESS" =~ ^[^:]+:[0-9]+$ ]]; then
  configError "USBMUXD_SOCKET_ADDRESS must be <host>:<port>, but it is '${USBMUXD_SOCKET_ADDRESS}'."
fi

if [[ "$isConfigValid" -eq 0 ]]; then
  logger "ERROR" "Invalid configuration. Exiting!"
  exit 0
fi

#### Wait for the STF services
# A restart may find the services up (e.g. after an update of STF): after STF_SERVICES_WAIT_TIMEOUT seconds the entrypoint
# asks for a restart up to STF_SERVICES_WAIT_RESTARTS times in a row, then it waits for them without a restart: the
# server is down (e.g. its maintenance), the device must come back with it

# checkStfServices: pendingServices keeps the ones of them that are not reachable, each one is logged
checkStfServices() {
  local var
  local unreachableServices=()
  for var in "${pendingServices[@]}"; do
    parseTcpUrl "${!var}"
    if isTcpReachable "$urlHost" "$urlPort"; then
      logger "INFO" "${var} '${!var}' is reachable."
    else
      logger "WARN" "${var} '${!var}' is not reachable."
      unreachableServices+=("$var")
    fi
  done
  pendingServices=("${unreachableServices[@]}")
}

pendingServices=("${stfServices[@]}")
deadline=$((SECONDS + STF_SERVICES_WAIT_TIMEOUT))
while :; do
  checkStfServices
  if [[ ${#pendingServices[@]} -eq 0 || $SECONDS -ge $deadline ]]; then
    break
  fi
  logger "WARN" "One more attempt in ${STF_SERVICES_WAIT_RETRY} seconds."
  pause "$STF_SERVICES_WAIT_RETRY"
done

if [[ ${#pendingServices[@]} -gt 0 ]]; then
  restarts="$(cat "$stfRestartsFile" 2> /dev/null)"
  [[ "$restarts" =~ ^[0-9]+$ ]] || restarts=0
  if [[ "$restarts" -lt "$STF_SERVICES_WAIT_RESTARTS" ]]; then
    mkdir -p "$(dirname "$stfRestartsFile")"
    echo "$((restarts + 1))" > "$stfRestartsFile"
    logger "ERROR" "STF services are not reachable: ${pendingServices[*]}. Restarting ($((restarts + 1)) of ${STF_SERVICES_WAIT_RESTARTS})!"
    exit 1
  fi
  logger "ERROR" "STF services are not reachable after ${restarts} restarts: ${pendingServices[*]}. Waiting for them, checked every ${STF_SERVICES_WAIT_RETRY} seconds."
  while [[ ${#pendingServices[@]} -gt 0 ]]; do
    pause "$STF_SERVICES_WAIT_RETRY"
    checkStfServices
  done
fi
rm -f "$stfRestartsFile"
logger "INFO" "All the STF services are reachable."

#### Forward usbmuxd (iOS)
# go-ios and the other tools read USBMUXD_SOCKET_ADDRESS themselves, /var/run/usbmuxd is forwarded for the ones that don't.
# WIRELESS=true: a device without usbmuxd, its connector relays WebDriverAgent; mcloud-agent sets it for the proxy
# connection (WebDriverAgent of another tool) and the simulators, a wireless device has the usbmuxd of its connector
if [[ "$PLATFORM_NAME" == "ios" && "$WIRELESS" == "true" ]]; then
  logger "INFO" "WIRELESS=true: usbmuxd is not forwarded, the device has no usb path."
elif [[ "$PLATFORM_NAME" == "ios" ]]; then
  usbmuxdHost="${USBMUXD_SOCKET_ADDRESS%:*}"
  usbmuxdPort="${USBMUXD_SOCKET_ADDRESS##*:}"
  isUsbmuxdForwarded=0
  deadline=$((SECONDS + USBMUXD_SOCKET_TIMEOUT))
  while :; do
    if isTcpReachable "$usbmuxdHost" "$usbmuxdPort"; then
      rm -f "$usbmuxdSocket"
      socat UNIX-LISTEN:"$usbmuxdSocket",fork,reuseaddr,mode=777 TCP:"$USBMUXD_SOCKET_ADDRESS" &
      socatPid=$!
      for _ in $(seq 1 50); do
        [[ -S "$usbmuxdSocket" ]] && break
        sleep 0.2
      done
      if [[ -S "$usbmuxdSocket" ]]; then
        isUsbmuxdForwarded=1
        break
      fi
      logger "WARN" "socat did not create ${usbmuxdSocket}."
      kill "$socatPid" 2> /dev/null
    else
      logger "WARN" "usbmuxd '${USBMUXD_SOCKET_ADDRESS}' is not reachable."
    fi
    [[ $SECONDS -ge $deadline ]] && break
    logger "WARN" "One more attempt in ${USBMUXD_SOCKET_PERIOD} seconds."
    pause "$USBMUXD_SOCKET_PERIOD"
  done

  if [[ "$isUsbmuxdForwarded" -eq 0 ]]; then
    logger "ERROR" "/var/run/usbmuxd is not forwarded to '${USBMUXD_SOCKET_ADDRESS}'. Restarting!"
    exit 1
  fi
  logger "INFO" "/var/run/usbmuxd is forwarded to '${USBMUXD_SOCKET_ADDRESS}'."
fi

#### Wait for WebDriverAgent (iOS)
if [[ "$PLATFORM_NAME" == "ios" ]]; then
  deadline=$((SECONDS + WDA_WAIT_TIMEOUT))
  until isWdaUp; do
    if [[ $SECONDS -ge $deadline ]]; then
      logger "ERROR" "WebDriverAgent does not answer ${wdaStatusUrl}. Restarting!"
      exit 1
    fi
    logger "WARN" "WebDriverAgent does not answer ${wdaStatusUrl}, one more attempt in 2 seconds."
    pause 2
  done
  logger "INFO" "WebDriverAgent is up: $(curl -s --max-time 5 "$wdaStatusUrl")"
fi

#### Broadcast the screen
# The screen WebSocket of STF (STF_PROVIDER_MIN_PORT) is also served as TCP on BROADCAST_PORT: the video recording of the
# appium container reads it. websocat is started again when it exits, until the entrypoint ends
entrypointPid=$$
(
  while kill -0 "$entrypointPid" 2> /dev/null; do
    websocat --binary "tcp-l:0.0.0.0:${BROADCAST_PORT}" "broadcast:ws://127.0.0.1:${STF_PROVIDER_MIN_PORT}"
    logger "WARN" "The screen broadcast (websocat) exited with $?, it is started again in 1 second."
    sleep 1
  done
) &
logger "INFO" "The screen WebSocket port ${STF_PROVIDER_MIN_PORT} is broadcast to the TCP port ${BROADCAST_PORT}."

#### Start STF
# The certificates of MCloud STF trusts besides the public CAs (MCLOUD_CA_PEM of mcloud-agent: the pinned self-signed
# certificate of MCloud, README.md#tls-of-mcloud of mcloud-agent)
if [[ -n "$MCLOUD_CA_PEM" ]]; then
  mkdir -p /tmp/zebrunner
  printf '%s\n' "$MCLOUD_CA_PEM" > /tmp/zebrunner/mcloud-ca.pem
  export NODE_EXTRA_CA_CERTS=/tmp/zebrunner/mcloud-ca.pem
  logger "INFO" "STF trusts the certificate of MCloud of MCLOUD_CA_PEM."
fi
# the pin of the TLS key of MCloud (MCLOUD_TLS_PIN of mcloud-agent): STF reads it itself, the requests with the node token
# go only to that key, whatever the chain, the name and NODE_TLS_REJECT_UNAUTHORIZED
if [[ -n "$MCLOUD_TLS_PIN" ]]; then
  logger "INFO" "STF sends the node token to the pinned TLS key of MCloud only (MCLOUD_TLS_PIN)."
fi
if [[ "$NODE_TLS_REJECT_UNAUTHORIZED" == "0" ]]; then
  logger "WARN" "NODE_TLS_REJECT_UNAUTHORIZED=0: STF does not verify the certificate of MCloud${MCLOUD_TLS_PIN:+ (the requests with the node token check its pinned key)}."
fi
storageUrl="${PUBLIC_IP_PROTOCOL}://${STF_PROVIDER_PUBLIC_IP}:${PUBLIC_IP_PORT}/"
socketProtocol="ws"
if [[ "$PUBLIC_IP_PROTOCOL" == "https" ]]; then
  socketProtocol="wss"
fi
# The cleanup between the uses of the device (README.md#stf-provider): STF_PROVIDER_CLEANUP turns it on, the
# apps of STF_PROVIDER_CLEANUP_KEEP_PACKAGES (the helpers of the farm) and of CLEANUP_KEEP_PACKAGES (the ones of the host)
# stay. The provider of Android reads both STF_PROVIDER_* as its options, ios-device gets them as its arguments. Before
# the unset of the empty STF_PROVIDER_* below, which would drop a keep list made of CLEANUP_KEEP_PACKAGES only
if [[ -n "${CLEANUP_KEEP_PACKAGES:-}" ]]; then
  export STF_PROVIDER_CLEANUP_KEEP_PACKAGES="${STF_PROVIDER_CLEANUP_KEEP_PACKAGES:+${STF_PROVIDER_CLEANUP_KEEP_PACKAGES},}${CLEANUP_KEEP_PACKAGES}"
fi
iosCleanupArgs=(--no-cleanup)
if [[ "${STF_PROVIDER_CLEANUP:-}" == true ]]; then
  iosCleanupArgs=(--cleanup)
  # read splits without the expansion of the file names: the patterns keep their *
  read -r -a keepPackages <<< "${STF_PROVIDER_CLEANUP_KEEP_PACKAGES//,/ }"
  # iOS: WebDriverAgent of the device stays by its exact bundle id, the WDA_BUNDLEID mcloud-agent passes (the one of
  # the connector); without it (an older mcloud-agent) STF keeps any *.xctrunner
  if [[ -n "${WDA_BUNDLEID:-}" ]]; then
    if [[ "$WDA_BUNDLEID" =~ ^[A-Za-z0-9.-]+$ ]]; then
      keepPackages+=("$WDA_BUNDLEID")
    else
      echo "WARN: WDA_BUNDLEID is not a bundle identifier, the cleanup keeps any *.xctrunner: '$WDA_BUNDLEID'" >&2
    fi
  fi
  if [[ ${#keepPackages[@]} -gt 0 ]]; then
    iosCleanupArgs+=(--cleanup-keep-packages "${keepPackages[@]}")
  fi
  # the reset of the state after the apps (STF ZEBRUNNER.md#cleanup-between-uses): the steps of STF_PROVIDER_CLEANUP_RESET
  # (one list for both platforms, unset: the default of STF) and the profiles of CLEANUP_KEEP_PROFILES that stay
  # besides the ones of the farm
  resetList="${STF_PROVIDER_CLEANUP_RESET:-}"
  read -r -a resetSteps <<< "${resetList//,/ }"
  if [[ ${#resetSteps[@]} -gt 0 ]]; then
    iosCleanupArgs+=(--cleanup-reset "${resetSteps[@]}")
  fi
  keepProfileList="${CLEANUP_KEEP_PROFILES:-}"
  read -r -a keepProfiles <<< "${keepProfileList//,/ }"
  if [[ ${#keepProfiles[@]} -gt 0 ]]; then
    iosCleanupArgs+=(--cleanup-keep-profiles "${keepProfiles[@]}")
  fi
fi

# The provider of Android reads the STF_PROVIDER_* variables as its options: an empty one would replace the default of its
# option and an unknown one (the dealers of iOS) stops it, so they are removed from its environment
unsetVars=(-u STF_PROVIDER_CONNECT_APP_DEALER -u STF_PROVIDER_CONNECT_DEV_DEALER)
# the names of the exported variables, one per word
for var in $(compgen -e); do
  if [[ "$var" == STF_PROVIDER_* && "$var" != STF_PROVIDER_CONNECT_*_DEALER && -z "${!var}" ]]; then
    unsetVars+=(-u "$var")
  fi
done

# The patterns are the lodash templates of STF
if [[ "$PLATFORM_NAME" == "android" ]]; then
  stfCommand=(env "${unsetVars[@]}" stf provider
    --allow-remote
    --connect-url-pattern "$connectUrlPattern"
    --storage-url "$storageUrl"
    --screen-ws-url-pattern "${socketProtocol}://${STF_PROVIDER_PUBLIC_IP}:${PUBLIC_IP_PORT}/d/${STF_PROVIDER_HOST}/<%= serial %>/<%= publicPort %>/")
else
  stfCommand=(stf ios-device
    --serial "$DEVICE_UDID"
    --device-name "$STF_PROVIDER_DEVICE_NAME"
    --host "$STF_PROVIDER_HOST"
    --screen-port "$STF_PROVIDER_MIN_PORT"
    --connect-port "$MJPEG_PORT"
    --provider "$STF_PROVIDER_NAME"
    --public-ip "$STF_PROVIDER_PUBLIC_IP"
    --group-timeout "$STF_PROVIDER_GROUP_TIMEOUT"
    --storage-url "$storageUrl"
    --screen-jpeg-quality "$STF_PROVIDER_SCREEN_JPEG_QUALITY"
    --screen-ping-interval "$STF_PROVIDER_SCREEN_PING_INTERVAL"
    --screen-ws-url-pattern "${socketProtocol}://${STF_PROVIDER_PUBLIC_IP}:${PUBLIC_IP_PORT}/d/${STF_PROVIDER_HOST}/${DEVICE_UDID}/${STF_PROVIDER_MIN_PORT}/"
    --boot-complete-timeout "$STF_PROVIDER_BOOT_COMPLETE_TIMEOUT"
    --heartbeat-interval "$STF_PROVIDER_HEARTBEAT_INTERVAL"
    --mute-master "$STF_PROVIDER_MUTE_MASTER"
    --connect-push "$STF_PROVIDER_CONNECT_PUSH"
    --connect-sub "$STF_PROVIDER_CONNECT_SUB"
    --connect-app-dealer "$STF_PROVIDER_CONNECT_APP_DEALER"
    --connect-dev-dealer "$STF_PROVIDER_CONNECT_DEV_DEALER"
    --connect-url-pattern "$connectUrlPattern"
    --wda-host "$WDA_HOST"
    --wda-port "$WDA_PORT"
    "${iosCleanupArgs[@]}")
fi

logger "INFO" "Starting STF ${PLATFORM_NAME}: ${stfCommand[*]}"
"${stfCommand[@]}" &
stfPid=$!
# docker stop sends SIGTERM to the entrypoint (PID 1): from now on STF gets it to stop gracefully (not stopBeforeStf)
trap 'kill -TERM "$stfPid" 2> /dev/null' TERM INT
wait "$stfPid"
exitStatus=$?
# wait is interrupted by a trapped signal before STF has stopped
while kill -0 "$stfPid" 2> /dev/null; do
  wait "$stfPid"
  exitStatus=$?
done
logger "WARN" "STF exited with ${exitStatus}."

# #184: the state of WebDriverAgent explains why STF has stopped
if [[ "$PLATFORM_NAME" == "ios" ]]; then
  logger "INFO" "WebDriverAgent status:"
  curl --verbose --max-time 5 "$wdaStatusUrl" 2>&1
fi

exit "$exitStatus"
