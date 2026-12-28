#!/bin/bash
# tests/release_pins.sh <version>: the hook of make release (tests/release.sh, CONVENTIONS.md#versions), run at the top
# of the worktree of the branch release-<version>: the STF base image of the release is pinned to the latest release
# of zebrunner/stf (its GitHub release marked Latest, CONVENTIONS.md#versions) by its tag and digest, in the Dockerfile
# and the README. develop takes
# stf:develop-latest and never gets the pin (README.md#build). It fails, and nothing is pushed, when zebrunner/stf has
# no release or its image is not published. It prints the pinned STF release: TAG_STF of the release of mcloud must
# be the same one. The changes are left to tests/release.sh, which commits them.
# Keep it compatible with the macOS system bash 3.2.

STF_REPO=zebrunner/stf
STF_IMAGE=public.ecr.aws/zebrunner/stf
# the STF base image of develop, of the release before (main) and of before the migration
STF_PATTERN='public\.ecr\.aws/zebrunner/stf:(develop-latest|[0-9][0-9.]*-develop-latest|[0-9][0-9.]*@sha256:[0-9a-f]{64})'
FILES=(Dockerfile README.md)
# the tag of the latest release of a repository (the GitHub release marked Latest: published, not a draft, not a
# prerelease), null without a release; the same as tests/release.sh
# shellcheck disable=SC2016 # the variables of GraphQL
LATEST_QUERY='query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { latestRelease { tagName } } }'

# die <message>: prints the error and exits with 1
die() {
  echo "release_pins: $1" >&2
  exit 1
}

# say <message>
say() {
  echo "release_pins: $1"
}

[[ $# -eq 1 && "$1" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "usage: tests/release_pins.sh <X.Y or X.Y.Z>"
version="$1"
for file in "${FILES[@]}"; do
  grep -qE "$STF_PATTERN" "$file" 2> /dev/null || die "${file} names no STF base image (${STF_IMAGE}:develop-latest)"
done

# the latest release of STF: a tag without a GitHub release or an older release of an earlier numbering is not one
stf="$(gh api graphql -f owner="${STF_REPO%/*}" -f name="${STF_REPO#*/}" -f query="$LATEST_QUERY" \
  --jq '.data.repository.latestRelease.tagName // ""')" || die "the latest release of ${STF_REPO} is not read: gh auth status"
[[ "$stf" =~ ^[0-9]+(\.[0-9]+)*$ ]] ||
  die "${STF_REPO} has no release (its latest GitHub release is not a tag X.Y or X.Y.Z: '${stf}'): release STF first"

digest="$(docker buildx imagetools inspect --format '{{.Manifest.Digest}}' "${STF_IMAGE}:${stf}" 2> /dev/null)"
[[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] ||
  die "the image ${STF_IMAGE}:${stf} of the STF release ${stf} is not published (docker buildx imagetools inspect)"
pin="${STF_IMAGE}:${stf}@${digest}"

for file in "${FILES[@]}"; do
  pinned="$(sed -E "s#${STF_PATTERN}#${pin}#g" "$file")" || die "${file} is not pinned"
  printf '%s\n' "$pinned" > "$file" || die "${file} is not written"
done
[[ "$(grep -cxF "FROM ${pin}" Dockerfile)" -eq 1 ]] || die "the FROM of the STF base image is not ${pin}"

say "the STF base image of ${version} is the STF release ${stf}: ${pin}"
say "TAG_STF of the release of mcloud must be ${stf} too"
