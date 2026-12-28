#!/bin/bash
# Tests of tests/release_pins.sh, the hook of make release, with gh and docker stubs on a copy of the Dockerfile and
# the README: the STF base image is pinned to the latest release of zebrunner/stf (its GitHub release marked Latest)
# by its tag and digest, a missing release or image fails it and changes nothing.
source "$(dirname "$0")/lib.sh"
cd "$REPO" || exit 1

require_cmd jq

STF=public.ecr.aws/zebrunner/stf
DIGEST="sha256:$(printf '1%.0s' {1..64})"
OLD_DIGEST="sha256:$(printf 'a%.0s' {1..64})"
TREE="${WORK}/tree"
# the STF base image of develop, of a release (the tests run on the branch release-<version> too) and of before the
# migration: the pattern of the hook
STF_ANY='public\.ecr\.aws/zebrunner/stf:(develop-latest|[0-9][0-9.]*-develop-latest|[0-9][0-9.]*@sha256:[0-9a-f]{64})'

# develop_of <file>: the file of this repository as on develop, with the STF base image stf:develop-latest
develop_of() {
  sed -E "s#${STF_ANY}#${STF}:develop-latest#g" "$1"
}

# gh api graphql: the latest release of ${WORK}/latest through the filter of --jq (none with an empty file), fails
# without the file; docker: the digest of ${WORK}/digest, fails without it
stub gh "(IFS='|'; echo \"gh|\$*\") >> '${WORK}/calls.log'
[[ -f '${WORK}/latest' ]] || exit 1
while [[ \$# -gt 0 && \"\$1\" != --jq ]]; do shift; done
jq -n --arg tag \"\$(cat '${WORK}/latest')\" \\
  '{data: {repository: {latestRelease: (if \$tag == \"\" then null else {tagName: \$tag} end)}}}' | jq -r \"\$2\""
stub docker "(IFS='|'; echo \"docker|\$*\") >> '${WORK}/calls.log'
cat '${WORK}/digest' 2> /dev/null"

# tree <stf image>: the worktree of a release, the Dockerfile and the README of this repository with that STF image
tree() {
  rm -rf "$TREE"
  mkdir -p "$TREE"
  develop_of Dockerfile | sed "s#${STF}:develop-latest#$1#" > "${TREE}/Dockerfile"
  develop_of README.md | sed "s#${STF}:develop-latest#$1#" > "${TREE}/README.md"
  reset_calls
}

# pins <version>: the output of the hook in the worktree, its status in ${WORK}/status
pins() {
  (cd "$TREE" && PATH="${WORK}/bin:${PATH}" "${REPO}/tests/release_pins.sh" "$@" 2>&1)
  echo "$?" > "${WORK}/status"
}

# unchanged <description>: the files of the worktree are the ones of develop
unchanged() {
  check "${1}: the Dockerfile is not changed" "FROM ${STF}:develop-latest" "$(grep "^FROM ${STF}:" "${TREE}/Dockerfile")"
  check "${1}: the README is not changed" "1" "$(grep -c "${STF}:develop-latest" "${TREE}/README.md")"
}

section "the pin of develop"
echo 3.10 > "${WORK}/latest"
echo "$DIGEST" > "${WORK}/digest"
tree "${STF}:develop-latest"
out="$(pins 3.5)"
check "the hook passes" "0" "$(cat "${WORK}/status")"
check "the latest release of zebrunner/stf" \
  "api|graphql|-f|owner=zebrunner|-f|name=stf|-f|query=query(\$owner: String!, \$name: String!) { repository(owner: \$owner, name: \$name) { latestRelease { tagName } } }|--jq|.data.repository.latestRelease.tagName // \"\"" \
  "$(calls gh)"
check "the digest of the latest release" \
  "buildx|imagetools|inspect|--format|{{.Manifest.Digest}}|${STF}:3.10" "$(calls docker)"
check "the Dockerfile takes the release by its tag and digest" "FROM ${STF}:3.10@${DIGEST}" \
  "$(grep "^FROM ${STF}:" "${TREE}/Dockerfile")"
check_contains "the README names the pin" "\`${STF}:3.10@${DIGEST}\`" "$(cat "${TREE}/README.md")"
check_not_contains "the README names no develop-latest image of STF" "${STF}:develop-latest" "$(cat "${TREE}/README.md")"
check "nothing else changes in the Dockerfile" "" \
  "$(diff <(develop_of Dockerfile | sed "s#${STF}:develop-latest#X#") <(sed "s#${STF}:3.10@${DIGEST}#X#" "${TREE}/Dockerfile"))"
check_contains "the pinned STF release is printed" "release_pins: the STF base image of 3.5 is the STF release 3.10: ${STF}:3.10@${DIGEST}" "$out"
check_contains "TAG_STF of mcloud is printed" "release_pins: TAG_STF of the release of mcloud must be 3.10 too" "$out"
check "no other file is left" "Dockerfile README.md" "$(find "$TREE" -mindepth 1 -exec basename {} \; | sort | xargs)"
out="$(pins 3.5)"
check "a second run: the same pin" "0 FROM ${STF}:3.10@${DIGEST}" \
  "$(cat "${WORK}/status") $(grep "^FROM ${STF}:" "${TREE}/Dockerfile")"

section "the pins of main"
for image in "${STF}:3.2@${OLD_DIGEST}" "${STF}:3.3-develop-latest"; do
  tree "$image"
  pins 3.5.1 > /dev/null
  check "${image%@*} (main merged into develop): pinned again" "0 FROM ${STF}:3.10@${DIGEST}" \
    "$(cat "${WORK}/status") $(grep "^FROM ${STF}:" "${TREE}/Dockerfile")"
  check_not_contains "${image%@*}: not in the README" "$image" "$(cat "${TREE}/README.md")"
done

section "refused"
tree "${STF}:develop-latest"
for args in "" "3" "3.5-rc1" "v3.5" "3.5 3.6"; do
  # the arguments are split on purpose: one or two of them
  # shellcheck disable=SC2086
  out="$(pins $args)"
  check "arguments '${args}': refused" "1" "$(cat "${WORK}/status")"
  check_contains "arguments '${args}': the usage" "release_pins: usage: tests/release_pins.sh <X.Y or X.Y.Z>" "$out"
done
check "a refused version reads no release" "" "$(calls gh)"
unchanged "a refused version"

echo v3.8.0 > "${WORK}/latest"
out="$(pins 3.5)"
check "a latest release that is not a version: fails" "1" "$(cat "${WORK}/status")"
check_contains "a latest release that is not a version: the error" \
  "release_pins: zebrunner/stf has no release (its latest GitHub release is not a tag X.Y or X.Y.Z: 'v3.8.0'): release STF first" "$out"
check "a latest release that is not a version: no image is inspected" "" "$(calls docker)"
unchanged "a latest release that is not a version"

: > "${WORK}/latest"
out="$(pins 3.5)"
check "no release of zebrunner/stf: fails" "1" "$(cat "${WORK}/status")"
check_contains "no release: the error" "release_pins: zebrunner/stf has no release" "$out"
unchanged "no release"

rm -f "${WORK}/latest"
out="$(pins 3.5)"
check "the latest release is not read: fails" "1" "$(cat "${WORK}/status")"
check_contains "the latest release is not read: the error" \
  "release_pins: the latest release of zebrunner/stf is not read: gh auth status" "$out"
unchanged "the latest release is not read"
echo 3.3 > "${WORK}/latest"

rm -f "${WORK}/digest"
out="$(pins 3.5)"
check "the image of the release is not published: fails" "1" "$(cat "${WORK}/status")"
check_contains "not published: the error" \
  "release_pins: the image ${STF}:3.3 of the STF release 3.3 is not published (docker buildx imagetools inspect)" "$out"
unchanged "not published"
echo "not a digest" > "${WORK}/digest"
pins 3.5 > /dev/null
check "not a digest: fails" "1" "$(cat "${WORK}/status")"
unchanged "not a digest"

echo "$DIGEST" > "${WORK}/digest"
sed -i.bak "s#^FROM ${STF}:.*#FROM ubuntu:26.04#" "${TREE}/Dockerfile"
rm -f "${TREE}/Dockerfile.bak"
out="$(pins 3.5)"
check "a Dockerfile without the STF base image: fails" "1" "$(cat "${WORK}/status")"
check_contains "without the STF base image: the error" "release_pins: Dockerfile names no STF base image" "$out"

finish
