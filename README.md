# Zebrunner MCloud Device

The STF provider of one Android or iOS device of [Zebrunner MCloud](https://github.com/zebrunner/mcloud): the `device-<name>-<udid>-stf` container that [mcloud-agent](https://github.com/zebrunner/mcloud-agent) starts next to the connector, appium and uploader containers of every device. It waits for the STF services (and for usbmuxd and WebDriverAgent of an iOS device), then runs the provider of [STF](https://github.com/zebrunner/stf) for the device: `stf provider` for Android, `stf ios-device` for iOS.

The image is based on the STF image `public.ecr.aws/zebrunner/stf` (Ubuntu 26.04, zebrunner/stf#1089) of the STF of [mcloud](https://github.com/zebrunner/mcloud) (`TAG_STF` of its `.env`) and is built for the platform of its base image: the STF image is `linux/amd64` and `linux/arm64` (zebrunner/stf#1063), so are go-ios and websocat; the build stops when the platform of the base image is not the target one.

> Follow the installation and configuration guide in [MCloud](https://github.com/zebrunner/mcloud) to reuse this image effectively.

## Image contents

| Component | Version |
| --- | --- |
| Base image | `public.ecr.aws/zebrunner/stf:3.3.1@sha256:df2f5867265940bda4d0ad2720dc8b02ba0b05537d551aa034f11b02fd7495bb`: the STF image of zebrunner/stf; `develop` takes the newest build of the `develop` of zebrunner/stf, not pinned by digest, a release pins the latest release of zebrunner/stf by its tag and digest (`tests/release_pins.sh`) |
| [go-ios](https://github.com/danielpaulus/go-ios) | 1.3.2, the version of [mcloud-ios-connector](https://github.com/zebrunner/mcloud-ios-connector); it replaces the go-ios of the base image |
| [websocat](https://github.com/vi/websocat) | 1.13.0, the static musl build of the platform (`x86_64` or `aarch64`) |
| `socat`, `curl`, `procps` | the versions of the Ubuntu release of the base image |

STF runs the go-ios commands `ios install`, `ios launch` and `ios reboot` for an iOS device. go-ios is built from its sources (checked by SHA-256) without cgo by `golang:1.26.5-alpine`: a static binary of the same version for both platforms, which does not depend on the glibc of the base image.

The image installs the tools of its entrypoint itself, so it does not depend on the ones of the STF base image (the reworked STF image of zebrunner/stf#1052 drops go-ios, socat and curl): `socat`, `curl` and `procps` from the Ubuntu release of the base image.

Everything the build downloads is pinned but the STF base image: the `golang` image of the `tools` stage by version and digest, go-ios and websocat by version and SHA-256. The STF base image of `develop` is the moving tag `develop-latest` on purpose: the image of `develop` is built on the newest STF of the `develop` of zebrunner/stf (published by its CI), so both are tested together before a release, which pins the base image to the latest release of zebrunner/stf by its tag and digest (`tests/release_pins.sh`, see [Build](#build); `tests/repo_test.sh` accepts these two forms only). So a build of `develop` may get another STF than the previous one. The Ubuntu packages are not pinned: their exact versions disappear from the mirror after an update.

## Build

```bash
make build VERSION=<tag>   # public.ecr.aws/zebrunner/mcloud-device:<tag> in the local docker
make push VERSION=<tag>    # built by docker buildx and pushed: docker login public.ecr.aws first
make release VERSION=<version>   # the pull request release: <version> of develop into main, with the STF pin
```

`make build` builds the image for the platform of this machine, `make push` builds `linux/amd64` and `linux/arm64` (`PLATFORMS`) with `docker buildx` and pushes them as one multi-platform image. `IMAGE_REPO` sets another repository (e.g. `IMAGE_REPO=registry.example.com/mcloud-device`), `VERSION` is the tag and the `org.opencontainers.image.version` label (`dev` by default, required by `push`). `make push` uses the buildx builder `mcloud` (docker-container driver), which it creates once; another platform than the one of the machine needs QEMU (`docker run --privileged --rm tonistiigi/binfmt --install all`).

Under emulation (an amd64 image on an Apple Silicon Mac) `stf ios-device` hangs on its first go-ios command, so the iOS simulators of a Mac need the arm64 image.

A release is a tag of git `X.Y` or `X.Y.Z` on `main` with its GitHub release, greater than the latest release (the GitHub release marked Latest); no file keeps the version, `develop` has none (CONVENTIONS.md#versions). The `publish` job of CI pushes the image of every merge into `develop` after all the checks passed: `public.ecr.aws/zebrunner/mcloud-device:develop-latest`, the newest commit of `develop` and the only image of `develop` kept (its label `org.opencontainers.image.version` is `develop-<sha>`, 7 characters of the commit; the earlier ones are deleted). Each platform is built on a runner of its own (arm64 on an arm64 runner) and pushed by digest (`PUSH_OUTPUT` of `make push`), then the job merges them into the image. A manual run of CI on `develop` (`gh workflow run ci.yml --ref develop`) publishes the image too: it is built on the newest `stf:develop-latest`, so a new STF reaches the devices without a change of this repository.

`make release VERSION=<version>` (`tests/release.sh`, README.md#the-releases of mcloud-conventions) opens the pull request `release: <version>` into `main` of the branch `release-<version>`: `develop` with `main` merged into it and the pin of the hook `tests/release_pins.sh <version>`, the STF base image of the `Dockerfile` and of [Image contents](#image-contents) set to the latest release of zebrunner/stf (its GitHub release marked Latest, a tag `X.Y` or `X.Y.Z`, read by `gh api graphql`; a tag without a GitHub release is not a release) by its tag and digest (`docker buildx imagetools inspect`), e.g. `public.ecr.aws/zebrunner/stf:<version>@sha256:<digest>`. The hook fails, and nothing is pushed, when zebrunner/stf has no release or its image is not published: release STF first. It prints the pinned STF release, which `TAG_STF` of the release of mcloud must be too. `develop` never gets the pin. When CI of the pull request passed, a maintainer merges it and tags the merge commit (the commands that `make release` prints): its CI pushes `public.ecr.aws/zebrunner/mcloud-device:<version>` and creates the GitHub release.

## Run

mcloud-agent creates the container (`roles/common/files/zebrunner-farm`, `device-<name>-<udid>-stf`, where `<name>` is the name of the device in `mcloud-devices.txt`), linked to the connector container of the device as `connector`:

```bash
# Android
docker run -d --name device-<name>-<udid>-stf --restart on-failure:50 --link device-<name>-<udid>-connector:connector \
  -e PLATFORM_NAME=android -e DEVICE_UDID=<udid> -e STF_PROVIDER_DEVICE_NAME="Pixel 8" \
  -e STF_PROVIDER_NAME=mcloud-linux -e STF_PROVIDER_HOST=agent.example.com \
  -e STF_PROVIDER_MIN_PORT=7404 -e STF_PROVIDER_MAX_PORT=7410 -p 7404-7410:7404-7410 \
  -e STF_PROVIDER_PUBLIC_IP=stf.example.com -e PUBLIC_IP_PORT=443 -e PUBLIC_IP_PROTOCOL=https \
  -e STF_PROVIDER_CONNECT_SUB=tcp://stf.example.com:7250 -e STF_PROVIDER_CONNECT_PUSH=tcp://stf.example.com:7270 \
  -e STF_NODE_TOKEN=<node token> -e STF_ZMQ_CURVE_SERVER_PUBLIC_KEY=<key> -e STF_ZMQ_CURVE_SECRET_KEY=<key> \
  public.ecr.aws/zebrunner/mcloud-device:<version>
# iOS: the same with
#   -e PLATFORM_NAME=ios -e WDA_HOST=connector -e WDA_WAIT_TIMEOUT=60
#   -e STF_PROVIDER_CONNECT_APP_DEALER=tcp://stf.example.com:7160 -e STF_PROVIDER_CONNECT_DEV_DEALER=tcp://stf.example.com:7260
# a device without usbmuxd (the proxy connection, a simulator) adds -e WIRELESS=true: its connector relays WebDriverAgent
```

## Configuration

Every variable but `WDA_BUNDLEID` has its default in the `Dockerfile`. The entrypoint validates the configuration before anything starts: every invalid variable is logged, then it exits with `0`. The numeric variables of the table must be non-negative integers, `STF_PROVIDER_MIN_PORT` must not be greater than `STF_PROVIDER_MAX_PORT`, a set `STF_PROVIDER_CONNECT_PORT` of Android must be a port `1024`-`65535`.

### Device

| Variable | Default | Description |
| --- | --- | --- |
| `PLATFORM_NAME` | `android` | `android` or `ios`, case-insensitive. |
| `DEVICE_UDID` | empty | The UDID of the device, required for iOS (`--serial` of `stf ios-device`). The provider of Android serves the device of the adb server of `STF_PROVIDER_ADB_HOST`. |
| `WIRELESS` | `false` | `true` for an iOS device without usbmuxd: usbmuxd is not forwarded, only WebDriverAgent of `WDA_HOST` is needed. mcloud-agent sets it for the `proxy` connection (WebDriverAgent started by another tool, e.g. for an Apple TV) and for the simulators (`ios-sim`), whose connector relays WebDriverAgent. A `wireless` device (lockdown over Wi-Fi) has usbmuxd: the netmuxd of its connector on Linux, the usbmuxd of the host on macOS, so it gets `WIRELESS=false`. The container always has a connector (`WDA_HOST=connector`). |

### STF services

| Variable | Default | Description |
| --- | --- | --- |
| `STF_PROVIDER_CONNECT_PUSH` | empty | The ZeroMQ PULL endpoint of STF, `tcp://<host>:<port>`, required. |
| `STF_PROVIDER_CONNECT_SUB` | empty | The ZeroMQ PUB endpoint of STF, `tcp://<host>:<port>`, required. |
| `STF_PROVIDER_CONNECT_APP_DEALER` | empty | The app-side ZeroMQ DEALER endpoint, `tcp://<host>:<port>`, required for iOS. It is not an option of the provider of Android, so it is removed from its environment. |
| `STF_PROVIDER_CONNECT_DEV_DEALER` | empty | The device-side ZeroMQ DEALER endpoint, `tcp://<host>:<port>`, required for iOS, removed for Android as above. |
| `STF_ZMQ_CURVE_SERVER_PUBLIC_KEY` | empty | The CURVE public key of the triproxies of the STF server (given to the node by its enrollment, `./zebrunner.sh join` of mcloud-agent), 64 hex characters, required: STF connects to ZeroMQ over CURVE only ([ZeroMQ of STF](https://github.com/zebrunner/stf/blob/develop/ZEBRUNNER.md#zeromq)). |
| `STF_ZMQ_CURVE_SECRET_KEY` | empty | The CURVE secret key of the device host (mcloud-agent makes it), 64 hex characters, required; the node enrolls with its public key, the STF server lets in the keys of the active nodes only. Neither logged nor traced. |
| `STF_NODE_TOKEN` | empty | The node token of the device host, `mcn1.<label>.<secret>` (the secret: 43 base64url characters), required: `./zebrunner.sh join` of mcloud-agent enrolls the node and passes its token. STF reads it itself: the provider (and its device processes) and `stf ios-device` prove with an HMAC of it that their devices belong to the node, and authenticate with it to the storage of STF (the screenshots and the application installs). STF rejects the registration of a device without a valid proof, and a revoked node stops it ([node enrollment of STF](https://github.com/zebrunner/stf/pull/1124)). A secret: neither logged nor traced by `VERBOSE=true`, an invalid one is reported without its value. |
| `STF_SERVICES_WAIT_TIMEOUT` | `300` | How long in seconds the entrypoint waits for the STF services above (TCP connections) before it asks for a restart. |
| `STF_SERVICES_WAIT_RETRY` | `30` | The delay in seconds between the checks of the unreachable services. |
| `STF_SERVICES_WAIT_RESTARTS` | `2` | How many restarts in a row the entrypoint asks for (exit `1`) when the services stay unreachable, then it waits for them without a restart (checked every `STF_SERVICES_WAIT_RETRY` seconds) and starts STF when they are back. The counter is kept in `/tmp/zebrunner/stf-services-restarts` (it survives the restarts of the container) and is reset by reachable services or by the end of the restarts. |

### Public address of STF

| Variable | Default | Description |
| --- | --- | --- |
| `STF_PROVIDER_PUBLIC_IP` | `localhost` | The public host of STF: the storage URL and the screen WebSocket URLs, required. |
| `PUBLIC_IP_PORT` | `80` | The public port of STF. |
| `PUBLIC_IP_PROTOCOL` | `http` | `http` or `https`, case-insensitive; `https` makes the screen WebSocket `wss`. |

### STF provider

The provider of Android reads every `STF_PROVIDER_*` variable as its option (`STF_PROVIDER_MIN_PORT` is `--min-port`), an empty one is removed from its environment, so its default applies. For iOS the entrypoint passes them to `stf ios-device` as options.

| Variable | Default | Description |
| --- | --- | --- |
| `STF_PROVIDER_NAME` | empty | The name of the provider in STF, required for iOS; for Android the hostname of the container by default. |
| `STF_PROVIDER_HOST` | `STF_PROVIDER_PUBLIC_IP` | The host of the provider (the farm host): the screen WebSocket path and the `adb connect` URL unless `REMOTE_CONNECT_HOST` is set. It must be the address of the node invite (`./zebrunner.sh node-invite` of mcloud, the address the server connects to): STF rejects the registration of the devices of another host with the token of the node. |
| `REMOTE_CONNECT_HOST` | `STF_PROVIDER_HOST` | The host the users run `adb connect <host>:<port>` with (the remote debug of STF, `--connect-url-pattern`), a host name or address without a scheme and a port. With the adb relay of mcloud (`ADB_RELAY=true`: the device hosts in a private LAN, their device ports forwarded by the MCloud server) it is the public name of MCloud. Not an option of the provider (not `STF_PROVIDER_*`). |
| `STF_PROVIDER_DEVICE_NAME` | empty | The name of the device in STF. |
| `STF_PROVIDER_ADB_HOST` | `connector` | Android: the adb server of the connector container. |
| `STF_PROVIDER_ADB_PORT` | `5037` | Android: the port of the adb server. |
| `STF_PROVIDER_MIN_PORT` | `7404` | The first port of the device: the screen WebSocket. |
| `STF_PROVIDER_MAX_PORT` | `7410` | The last port of the device. |
| `STF_PROVIDER_CONNECT_PORT` | empty | Android: the fixed remote debug port of the device (`adb connect <host>:<port>`, `--connect-port` of the provider), `1024`-`65535`; empty: the second port of `STF_PROVIDER_MIN_PORT`..`STF_PROVIDER_MAX_PORT`. mcloud-agent sets it from the `connect_port` setting of the device and publishes the port. Needs an STF image with the `--connect-port` option of `stf provider`: the provider of an older one stops on the unknown option. iOS ignores it (`--connect-port` of `stf ios-device` is `MJPEG_PORT`). |
| `STF_PROVIDER_BOOT_COMPLETE_TIMEOUT` | `60000` | How long in milliseconds to wait for the boot of the device. |
| `STF_PROVIDER_CLEANUP` | `true` | Android and iOS: when a device is released, uninstall the applications installed since its container started (by the user, by a test), so the next user does not get them; the applications of the first start of the container (a restart of the device or of STF keeps that list), WebDriverAgent (iOS: `WDA_BUNDLEID`, else any `*.xctrunner`) and the keep lists stay. Then the state a user leaves is reset (`STF_PROVIDER_CLEANUP_RESET`). The accounts (e.g. Google), the user CA certificates of Android and the data of the kept applications are not reset. `false`: the applications and the state stay from use to use. |
| `STF_PROVIDER_CLEANUP_KEEP_PACKAGES` | `io.appium.uiautomator2.server,io.appium.uiautomator2.server.test,io.appium.settings,com.hmdm.launcher,com.hmdm.pager` | The applications the cleanup keeps: the helpers of the farm installed after the start (the UiAutomator2 server and its test package, the settings of Appium, the agent and the pager of the MDM). Ids or prefixes ending with `*`, separated by commas. Prefer exact ids: a prefix keeps any application of a user whose id starts with it, which then outlives the cleanup. |
| `CLEANUP_KEEP_PACKAGES` | empty | More applications the cleanup keeps, the ones of the host (mcloud-agent), added to `STF_PROVIDER_CLEANUP_KEEP_PACKAGES`. |
| `STF_PROVIDER_CLEANUP_RESET` | empty | The steps of the reset of the state after the applications, separated by commas; empty: every step but `media`; `none`: no step. Android: `proxy` (the global HTTP proxy off), `dns` (a Private DNS host name back to the default), `accessibility` (the accessibility services of the applications not of the keep lists off), `clipboard` (emptied), `wifi` (the Wi-Fi networks saved since the first start forgotten, Android 11+), `downloads` (`/sdcard/Download` emptied), `media` (DCIM, Pictures, Movies, Music, Documents emptied), `report` (the device admins and accounts added since the first start logged: adb cannot remove them); iOS: `profiles` (the configuration profiles installed since the first start removed with their root certificates, but the ones of the farm). One list for both platforms, each runs its steps; every step is logged and never stops STF (STF `ZEBRUNNER.md#cleanup-between-uses`). A farm whose devices need a global proxy leaves `proxy` out. |
| `STF_PROVIDER_CLEANUP_KEEP_WIFI` | empty | Android: the SSIDs of the Wi-Fi networks the cleanup keeps besides the ones of the first start (e.g. a network the MDM adds later), separated by commas. |
| `CLEANUP_KEEP_PROFILES` | empty | iOS: the identifiers of the configuration profiles the cleanup keeps besides the ones of the first start and of the farm (the enrollment profile and the ready profiles of mcloud-mdm, the Wi-Fi profile of `zebrunner.sh mdm supervise`), separated by commas; e.g. a custom `MDM_PROFILE_ID` of mcloud-mdm or a profile its admin UI installs. |
| `WDA_BUNDLEID` | unset | iOS: the bundle id of WebDriverAgent on the device (mcloud-agent passes the one of the connector), which the cleanup keeps; any other `*.xctrunner` is then an application of a user. Unset: the cleanup keeps any `*.xctrunner`. |
| `STF_PROVIDER_GROUP_TIMEOUT` | `3600` | The timeout in seconds of the automatic release of an inactive device. |
| `STF_PROVIDER_HEARTBEAT_INTERVAL` | `10000` | The interval in milliseconds of the heartbeat messages. |
| `STF_PROVIDER_LOCK_ROTATION` | `false` | Ignored: STF always locks the rotation a user sets and turns a rotated Android device back to portrait when it is released ([zebrunner/stf#1217](https://github.com/zebrunner/stf/pull/1217)). |
| `STF_PROVIDER_MUTE_MASTER` | `never` | Mute the master volume: `always`, `inuse` or `never`. |
| `STF_PROVIDER_SCREEN_JPEG_QUALITY` | `30` | The JPEG quality of the screen. |
| `STF_PROVIDER_SCREEN_PING_INTERVAL` | `30000` | The interval in milliseconds of the pings of the screen WebSocket. |
| `STF_PROVIDER_SCREEN_RESET` | `false` | Android: go back to the home screen when the device is released; off not to hide the applications of the automated runs. |
| `STF_PROVIDER_VNC_INITIAL_SIZE` | `600x800` | Android: the initial size of the VNC server. |
| `STF_PROVIDER_VNC_PORT` | `5900` | Android: the port of the VNC server. |
| `BROADCAST_PORT` | `2223` | The TCP port of the screen broadcast (websocat): the screen WebSocket of `STF_PROVIDER_MIN_PORT` for the video recording of the appium container (`BROADCAST_HOST=device`). |
| `ZMQ_TCP_KEEPALIVE` | `1` | The TCP keepalive of ZeroMQ: against the gray screen after 48 hours without a restart ([android-device#70](https://github.com/zebrunner/android-device/issues/70), [openstf/stf#100](https://github.com/openstf/stf/issues/100)). |
| `ZMQ_TCP_KEEPALIVE_IDLE` | `600` | The idle time in seconds of the ZeroMQ keepalive. |
| `MCLOUD_CA_PEM` | empty | The certificates of MCloud (PEM) STF trusts besides the public CAs: the entrypoint writes them to a file for `NODE_EXTRA_CA_CERTS`. mcloud-agent passes the pinned self-signed certificate of a farm ([TLS of MCloud](https://github.com/zebrunner/mcloud-agent#tls-of-mcloud)). STF verifies the certificate of MCloud (the storage, the API): a self-signed one without `MCLOUD_CA_PEM` is refused. `NODE_TLS_REJECT_UNAUTHORIZED=0` (not set by the image) turns the verification off, the entrypoint warns about it. |
| `MCLOUD_TLS_PIN` | empty | The pin of the TLS key of MCloud (base64 of the SHA-256 of its public key, as `curl --pinnedpubkey sha256//<pin>` takes it; several separated by `;` or `,`), the pin of the join string mcloud-agent passes with `STF_TLS_PIN` ([TLS of MCloud](https://github.com/zebrunner/mcloud-agent#tls-of-mcloud)). STF reads it itself ([zebrunner/stf](https://github.com/zebrunner/stf/blob/develop/ZEBRUNNER.md#storage)): the requests with the node token to the storage (the uploads, the downloads of the apps) go only to a server of that key, whatever its chain, its name and `NODE_TLS_REJECT_UNAUTHORIZED`. An invalid value is a configuration error of the entrypoint. Empty: the certificate is verified as before. |

### iOS

| Variable | Default | Description |
| --- | --- | --- |
| `WDA_HOST` | `connector` | The host of WebDriverAgent: the connector container, which serves or relays WebDriverAgent for every connection. |
| `WDA_PORT` | `8100` | The port of WebDriverAgent. |
| `MJPEG_PORT` | `8101` | The MJPEG port of WebDriverAgent: the screen of `stf ios-device` (its `--connect-port`). |
| `WDA_WAIT_TIMEOUT` | `30` | How long in seconds the entrypoint waits for `http://${WDA_HOST}:${WDA_PORT}/status`. |
| `USBMUXD_SOCKET_ADDRESS` | `connector:2222` | usbmuxd of the connector container, `<host>:<port>`, required unless `WIRELESS=true`. go-ios reads it itself, the entrypoint also forwards `/var/run/usbmuxd` to it for the tools that don't. |
| `USBMUXD_SOCKET_TIMEOUT` | `60` | How long in seconds the entrypoint waits for usbmuxd. |
| `USBMUXD_SOCKET_PERIOD` | `5` | The delay in seconds between the checks of usbmuxd. |
| `GO_IOS_AGENT_HOST` | `connector` | The host of the go-ios tunnel API (port `60105`). The connector container shares its userspace tunnel for iOS newer than 17.4.0, so go-ios in this container (logs, apps, files, network info) reaches iOS 17+ services through it without a tunnel of its own. |

### Logs and debug

| Variable | Default | Description |
| --- | --- | --- |
| `IMAGE_VERSION` | the `VERSION` of the build | The version of the image in the first log line. |
| `LOGGER_LEVEL` | `INFO` | The minimum level of the entrypoint logs: `DEBUG`, `INFO`, `WARN` or `ERROR`. |
| `DEBUG` | `false` | `true` keeps the container alive for `DEBUG_TIMEOUT` seconds after the entrypoint exits. |
| `DEBUG_TIMEOUT` | `3600` | The pause of the debug mode in seconds. |
| `VERBOSE` | `false` | `true` traces the commands of the entrypoint (`set -x`), but the checks of the secrets (`STF_NODE_TOKEN`, the CURVE keys): their values are not traced. |

## Startup

1. The configuration is validated (see [Configuration](#configuration)).
2. The STF services are awaited: push and sub (the dealers of iOS are options of `ios-device`, which does not connect to them: they are checked, not awaited). Every unreachable one is checked again every `STF_SERVICES_WAIT_RETRY` seconds, up to `STF_SERVICES_WAIT_TIMEOUT` seconds, then the container is restarted (`STF_SERVICES_WAIT_RESTARTS` times in a row); after the restarts they are awaited as long as they are down.
3. iOS: `/var/run/usbmuxd` is forwarded to `USBMUXD_SOCKET_ADDRESS` (socat, skipped with `WIRELESS=true`), then WebDriverAgent is awaited.
4. The screen WebSocket is broadcast to `BROADCAST_PORT`; websocat is started again a second after it exits.
5. STF starts: `stf provider` for Android, `stf ios-device` for iOS. The entrypoint passes `SIGTERM` of `docker stop` to STF, so it stops gracefully, and exits with the exit code of STF. For iOS the status of WebDriverAgent is logged after STF (#184).

`docker stop` before the start of STF (e.g. while the STF services are awaited) ends the waits at once: the entrypoint, PID 1 of the container, stops its background processes and exits with `0`. STF needs up to 10 seconds to stop (the timeout of its shutdown handlers, also the time the provider gives the processes of its devices), as long as the default stop timeout of docker: stop the container with a longer timeout, e.g. `docker stop --time 30` as `zebrunner-farm` of mcloud-agent does (zebrunner/mcloud-agent#489), or docker kills STF (exit code `137`) before it unregisters the device.

The image runs as `stf`, the user of the base image: the forwarded usbmuxd socket is `/tmp/usbmuxd/usbmuxd`, `/var/run/usbmuxd` is a symlink to it.

## Limitations

- The main repository [zebrunner/stf](https://github.com/zebrunner/stf) is being reworked (`sync/upstream-master`): a new base image may change the options of `stf provider` and `stf ios-device`. The base image of `develop` follows the `develop` of STF (see [Image contents](#image-contents)), Dependabot does not update it: `make docker` of every build starts both commands with the options of the entrypoint and fails on an unknown option, so a changed option of STF fails the next build of `develop` before its image is published.
- `STF_PROVIDER_CONNECT_PUSH`, `STF_PROVIDER_CONNECT_SUB` and the dealers are single endpoints.

## Exit codes and health

- `0`: a problem a restart does not fix: an invalid configuration (every invalid variable is logged). Also `0` when STF stops gracefully (`docker stop` with a timeout longer than 10 seconds, see [Startup](#startup)) or when `docker stop` stops the container before the start of STF. STF services unreachable after `STF_SERVICES_WAIT_RESTARTS` restarts in a row are awaited without an exit: the device comes back with the server.
- `1`: a restart may fix it: unreachable STF services (up to `STF_SERVICES_WAIT_RESTARTS` times in a row), usbmuxd or WebDriverAgent of an iOS device not available.
- Otherwise the exit code of STF.
- The healthcheck of the image is the STF process (`pgrep -f "stf (provider|ios-device)"`), mcloud-agent shows the health state of the container. It runs every 10 s during the start period of 120 s (`--start-interval`, Docker Engine 25+; an older engine checks every 60 s from the start), then every 60 s: docker does not act on `unhealthy`, and every check is a `docker exec` of ~60 ms of CPU, which adds up on a host with many devices.
- Set `DEBUG=true` to keep the container alive for `DEBUG_TIMEOUT` seconds after the entrypoint exits, and `LOGGER_LEVEL=DEBUG` or `VERBOSE=true` for more output.

## Development

`make help` lists the targets, `make check` runs all of them as CI does (every step runs, the failed ones fail the target):

| Target | What it checks |
| --- | --- |
| `make lint` | `tests/lint.sh`: yamllint, actionlint, hadolint, pymarkdown, `bash -n`, ShellCheck and shfmt (style of `.editorconfig`), every env var of the `Dockerfile` documented in this README, the versions of the `Dockerfile` in [Image contents](#image-contents), the text file checks of CONVENTIONS.md. The tools are installed into `.venv` from `tests/requirements-lint.txt`; hadolint comes from `brew install hadolint` on macOS. |
| `make test` | The static checks of the repository (`tests/repo_test.sh`: the pins and the env vars of the `Dockerfile`, the Dependabot configuration), the commands of `make build` and `make push` with a docker stub (`tests/make_test.sh`), the STF pin of `make release` with gh and docker stubs (`tests/release_pins_test.sh`) and the tests of `util/logger.sh`, `util/debug.sh` and `entrypoint.sh` (`tests/entrypoint_test.sh`): configuration validation, the wait for the STF services and its restarts, usbmuxd, WebDriverAgent, the options and the environment of `stf provider` and `stf ios-device`, the exit codes and `SIGTERM` (passed to STF, or the stop of the waits before it). The tools are stubs (`stf`, `socat`, `curl`, `websocat`, ...), so no docker, no STF and no device are needed, but bash 4+ is (on macOS `brew install bash`) and python3. |
| `make docker` | `tests/image_test.sh`: builds the image (`PLATFORM`, `linux/amd64` by default, `IMAGE` overrides its tag, `REBUILD=true` rebuilds it), checks its contents, configuration, configuration validation, the restart of unreachable services, and starts STF of Android and iOS against fake STF services, adb, usbmuxd and WebDriverAgent: health, the broadcast port, usbmuxd as a non-root user, a graceful `docker stop`, also of the wait for unreachable STF services. |

Every test script prints its checks and writes JUnit XML into `JUNIT_DIR` when it is set.

The GitHub Actions workflow `.github/workflows/ci.yml` runs the jobs `lint` (`make lint`, the reusable workflow of mcloud-conventions), `private-values` (no value of a real farm, CONVENTIONS.md#private-values), `tests` (`make test`) and `docker` (`make docker`) on pushes, pull requests and merge groups of `develop` and `main`, on the tags of the releases and by hand; then `publish` (the image, see [Build](#build)) and, for a tag, `release`. The jobs of the tests (`tests` and `docker`) skip their steps on the code that passed them before, e.g. after a change of the documentation only (the patterns of `.github/tested-tree-ignore`, README.md#the-tested-trees of mcloud-conventions). A pull request is merged through the merge queue of `develop`: `gh pr merge <number>`, without `--delete-branch`; the group tests the merge with the latest `develop` once, and its push skips the tests (README.md#the-merge-queue of mcloud-conventions).

Dependabot (`.github/dependabot.yml`) opens one pull request a week with the updates of the GitHub Actions (a group; the security updates stay one pull request each); the shared linters of `tests/requirements-lint.txt` are updated in mcloud-conventions. go-ios and websocat are updated by hand: the version, the digest or the SHA-256 in the `Dockerfile` and the [Image contents](#image-contents); the base image of `develop` is the moving `stf:develop-latest`, the one of a release is pinned by `make release` (see [Build](#build)).

The conventions of the style, the formatting and the tooling of this repository are in [CONVENTIONS.md](CONVENTIONS.md), the same in all the MCloud repositories.

## Support

Feel free to support the development with a [**donation**](https://www.paypal.com/donate/?hosted_button_id=MNHYYCYHAKUVA) for the next improvements.

<p align="center">
  <a href="https://zebrunner.com/"><img alt="Zebrunner" src="https://github.com/zebrunner/zebrunner/raw/master/docs/img/zebrunner_intro.png"></a>
</p>

- [Zebrunner PRO](https://zebrunner.com)
- [Zebrunner CE](https://zebrunner.github.io/community-edition)
- [Zebrunner Reporting](https://zebrunner.com/documentation)
- [Carina Guide](http://zebrunner.github.io/carina)
- [Demo Project](https://github.com/zebrunner/carina-demo)
- [Telegram Channel](https://t.me/zebrunner)

## License

[Apache License 2.0](LICENSE)
