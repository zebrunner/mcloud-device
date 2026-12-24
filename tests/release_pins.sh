#!/bin/bash
# tests/release_pins.sh <version>: the hook of make release (tests/release.sh, CONVENTIONS.md#versions), run at the top
# of the worktree of the branch release-<version>: the STF base image of the release is pinned to the latest release
# of zebrunner/stf (its highest tag of numbers) by its tag and digest, in the Dockerfile and the README. develop takes
# stf:develop-latest and never gets the pin (README.md#build). It fails, and nothing is pushed, when zebrunner/stf has
# no release or its image is not published. It prints the pinned STF release: TAG_STF of the release of mcloud must
# be the same one. The changes are left to tests/release.sh, which commits them.
# Keep it compatible with the macOS system bash 3.2.

STF_REPO=zebrunner/stf
STF_IMAGE=public.ecr.aws/zebrunner/stf
# the STF base image of develop, of the release before (main) and of before the migration
STF_PATTERN='public\.ecr\.aws/zebrunner/stf:(develop-latest|[0-9][0-9.]*-develop-latest|[0-9][0-9.]*@sha256:[0-9a-f]{64})'
FILES=(Dockerfile README.md)

# die <message>: prints the error and exits with 1
die() {
  echo "release_pins: $1" >&2
  exit 1
}

# say <message>
say() {
  echo "release_pins: $1"
}

# greater <a> <b>: the version a is greater than b, a missing number is 0 (3.2 is 3.2.0), as tests/release.sh
greater() {
  local IFS=. i x y
  local -a a b
  read -r -a a <<< "$1"
  read -r -a b <<< "$2"
  for ((i = 0; i < ${#a[@]} || i < ${#b[@]}; i++)); do
    x=$((10#${a[i]:-0}))
    y=$((10#${b[i]:-0}))
    if ((x != y)); then
      ((x > y))
      return
    fi
  done
  return 1
}

[[ $# -eq 1 && "$1" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "usage: tests/release_pins.sh <X.Y or X.Y.Z>"
version="$1"
for file in "${FILES[@]}"; do
  grep -qE "$STF_PATTERN" "$file" 2> /dev/null || die "${file} names no STF base image (${STF_IMAGE}:develop-latest)"
done

# the releases of STF are the tags of numbers of zebrunner/stf
tags="$(gh api --paginate "repos/${STF_REPO}/tags?per_page=100" --jq '.[].name')" ||
  die "the tags of ${STF_REPO} are not read: gh auth status"
stf=""
while read -r tag; do
  [[ "$tag" =~ ^[0-9]+(\.[0-9]+)*$ ]] || continue
  if [[ -z "$stf" ]] || greater "$tag" "$stf"; then
    stf="$tag"
  fi
done <<< "$tags"
[[ -n "$stf" ]] || die "${STF_REPO} has no release (a tag X.Y or X.Y.Z): release STF first"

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
