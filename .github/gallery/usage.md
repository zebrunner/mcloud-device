# Usage of mcloud-device

## Run

Deploy it with the farm: the installation guide of [Zebrunner MCloud](https://github.com/zebrunner/mcloud) (the head) and [mcloud-agent](https://github.com/zebrunner/mcloud-agent) (the device hosts) sets its configuration. The environment variables, the ports and the health check of the image are in [its README](https://github.com/zebrunner/mcloud-device/blob/develop/README.md).

## Tags

| Tag | The image |
| --- | --- |
| `<version>`, e.g. `3.1.3` | a release, never overwritten: [the releases](https://github.com/zebrunner/mcloud-device/releases) |
| `<version>-develop-latest` | the newest build of the `develop` branch, the only one kept (its label `org.opencontainers.image.version` is `<version>-develop-<sha>`, the first 7 characters of the commit) |

Use a release in production. The other tags are the builds of the earlier processes and are not supported.
