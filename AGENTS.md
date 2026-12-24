# Agent instructions

The instructions for the AI coding agents in this repository ([AGENTS.md](https://agents.md)).

[//]: <> (>>> mcloud-conventions)

## MCloud rules

The rules of all the Zebrunner MCloud repositories, synced from [mcloud-conventions](https://github.com/zebrunner/mcloud-conventions); the sections after this one are the project part.

- [CONVENTIONS.md](CONVENTIONS.md) is binding: the layout, the style, the tests, the checks and the Git rules of the repository; read it before a change. README.md documents the project and its `make` targets.
- The shared files listed in `.mcloud-conventions` and the shared blocks between the `>>> mcloud-conventions` and `<<< mcloud-conventions` markers (this one too) are changed in mcloud-conventions only: `make lint` fails when one of them is changed here.
- `make check` runs what CI runs and passes before a push; a change of the behavior comes with its tests and its documentation.
- The files are ASCII only (`-`, `...`, `->`, not the typographic dash, ellipsis or arrow); the comments and the documentation are in English.
- The pull requests go into `develop`; the branches and the commit messages follow [Git](CONVENTIONS.md#git).
- The repository is public: no secrets (tokens, keys, passwords, certificates) and no data of a real farm in the files, the commits, the pull requests and the issues: IP addresses, host and domain names, user names, device names, serials, UDIDs, IMEIs, MAC addresses, Wi-Fi names, logs and outputs of real hosts. The examples use the addresses of RFC 5737 (`192.0.2.10`), the names of RFC 2606 (`mcloud.example.com`) and fake serials.
- A change stays in the scope of its task; security and the function come before the looks: a cosmetic change does not change the behavior or an output.

[//]: <> (<<< mcloud-conventions)

## This repository

mcloud-device is the docker image of shell scripts of the STF provider of one device of the farm; README.md documents it, its `## Development` section the `make` targets and what they check.

- `make test` runs `tests/*_test.sh` but `DOCKER_TESTS` with stubs of the tools, no docker and no device; `make docker` runs `DOCKER_TESTS`: the image is built once, `REBUILD=true` rebuilds it.
- The STF base image of `develop` is `stf:develop-latest`, never pinned there; `make release` pins it to the latest release of zebrunner/stf by tag and digest with the hook `tests/release_pins.sh` (README.md#build).
