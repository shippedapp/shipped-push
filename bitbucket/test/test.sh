#!/usr/bin/env bash
# Tests the pipe image the way Bitbucket runs it: a clone owned by another user, mounted at its
# own path, with the BITBUCKET_* variables of a tag build.
#
#   IMAGE=shipped-push-pipe:test bash test/test.sh
set -euo pipefail

IMAGE="${IMAGE:?set IMAGE to the image to test}"
# Under the current directory, because Bitbucket only mounts paths inside the clone.
work="$(mktemp -d -p "$PWD" .pipe-test.XXXXXX)"
# Bitbucket runs the build and the containers it starts as different users, so the container
# must be allowed into this directory and able to write its output there.
chmod 0777 "$work"
cleanup() {
  # The dry run writes its files as root, so remove them from inside a container.
  docker run --rm -v "$work:$work" --entrypoint rm "$IMAGE" -rf "$work/out" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

repo="$work/repo"
g() { git -C "$repo" -c user.name='Ana Silva' -c user.email=ana@example.com "$@"; }
mkdir "$repo"
g init -q -b main
c() { echo "$1" >> "$repo/file.txt"; g add .; g commit -q -m "$1"; }
c 'init'; g tag -a v1.0.0 -m v1.0.0
c 'ABC-1 add invoices'; c 'ABC-2 rounding'; g tag -a v1.1.0 -m v1.1.0
c 'WEB-1 other family'; g tag -a web@2.0.0 -m web@2.0.0

pipe() {
  docker run --rm -v "$work:$work" -w "$repo" \
    -e BITBUCKET_BUILD_NUMBER=7 -e BITBUCKET_REPO_FULL_NAME=acme/api "$@" "$IMAGE"
}
fails=0
check() { if "${@:2}"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
field() { jq -r "$1" "$work/out/api_v1.1.0.part0.json"; }

pipe -e COMPONENT=api -e BITBUCKET_TAG=v1.1.0 -e OUT_DIR="$work/out" -e DEBUG=true
check 'sends the tag of the build' [ "$(field .tag.name)" = v1.1.0 ]
check 'finds the previous tag' [ "$(field .previousTag.name)" = v1.0.0 ]
check 'sends the two commits of the range' [ "$(field '.commits | length')" = 2 ]
check 'uses the https address of the repository' [ "$(field .repo.url)" = https://bitbucket.org/acme/api ]
check 'builds the commit link template' [ "$(field .repo.commitUrlTemplate)" = 'https://bitbucket.org/acme/api/commits/{sha}' ]
check 'links the pipeline run' [ "$(field .source.runUrl)" = https://bitbucket.org/acme/api/pipelines/results/7 ]
check 'names the CI' [ "$(field .source.ci)" = bitbucket-pipelines ]

pipe -e COMPONENT=api -e BITBUCKET_TAG=v1.1.0 -e NO_AUTHORS=true -e OUT_DIR="$work/out"
check 'NO_AUTHORS leaves author names out' [ "$(field '.commits[0].authorName')" = null ]

out="$(pipe -e COMPONENT=api -e BITBUCKET_TAG=web@2.0.0 -e OUT_DIR="$work/out2" 2>&1)" && code=0 || code=$?
check 'a tag of another family is skipped' [ "$code" = 0 ]
check 'and says so' grep -q "does not match 'v\*'" <<<"$out"

pipe -e BITBUCKET_TAG=v1.1.0 >/dev/null 2>&1 && code=0 || code=$?
check 'a missing COMPONENT exits 2' [ "$code" = 2 ]

pipe -e COMPONENT=api -e BITBUCKET_TAG=v1.1.0 >/dev/null 2>&1 && code=0 || code=$?
check 'a missing SHIPPED_URL exits 2' [ "$code" = 2 ]

# Nothing listens on this port: the push fails, which must not fail the build unless STRICT is set.
unreachable=(-e COMPONENT=api -e BITBUCKET_TAG=v1.1.0 -e SHIPPED_URL=http://127.0.0.1:9/ -e SHIPPED_SECRET=test)
pipe "${unreachable[@]}" >/dev/null 2>&1 && code=0 || code=$?
check 'a failed push exits 0' [ "$code" = 0 ]
pipe "${unreachable[@]}" -e STRICT=true >/dev/null 2>&1 && code=0 || code=$?
check 'a failed push exits 1 with STRICT' [ "$code" = 1 ]

[ "$fails" = 0 ] || { echo "$fails check(s) failed"; exit 1; }
echo 'all checks passed'
