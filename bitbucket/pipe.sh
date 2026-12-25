#!/usr/bin/env bash
# Entry point of the Bitbucket Pipe: turns the pipe's variables into shipped-push.sh options.
#
# Required: COMPONENT, SHIPPED_URL, SHIPPED_SECRET
# Optional: TAG_GLOB, TAG, PATHS, BACKFILL, SKIP_PRERELEASE_BASE, NO_AUTHORS, STRICT, OUT_DIR, DEBUG
set -euo pipefail

is_true() { [ "${1:-}" = "true" ] || [ "${1:-}" = "True" ] || [ "${1:-}" = "1" ]; }

if [ -z "${COMPONENT:-}" ]; then
  printf 'shipped: ERROR: the COMPONENT variable is missing (the component name in Shipped, for example api)\n' >&2
  exit 2
fi

# The clone is mounted from the build container and belongs to another user, which git refuses
# to read until the directory is marked as safe.
git config --global --add safe.directory '*'

args=(--component "$COMPONENT")
if [ -n "${TAG_GLOB:-}" ]; then args+=(--tag-glob "$TAG_GLOB"); fi
if [ -n "${TAG:-}" ]; then args+=(--tag "$TAG"); fi
if [ -n "${PATHS:-}" ]; then args+=(--paths "$PATHS"); fi
if [ -n "${BACKFILL:-}" ]; then args+=(--backfill "$BACKFILL"); fi
if is_true "${SKIP_PRERELEASE_BASE:-}"; then args+=(--skip-prerelease-base); fi
if is_true "${NO_AUTHORS:-}"; then args+=(--no-authors); fi
if is_true "${STRICT:-}"; then args+=(--strict); fi
if [ -n "${OUT_DIR:-}" ]; then args+=(--out-dir "$OUT_DIR"); fi

if is_true "${DEBUG:-}"; then
  {
    printf 'shipped: debug: shipped-push %s, %s, jq %s\n' "$(bash /shipped-push.sh --version)" "$(git --version)" "$(jq --version)"
    printf 'shipped: debug: directory %s, tag of this build: %s\n' "$PWD" "${BITBUCKET_TAG:-none}"
    printf 'shipped: debug: shallow clone: %s, tags in the clone: %s\n' \
      "$(git rev-parse --is-shallow-repository 2>/dev/null || echo unknown)" "$(git tag --list | wc -l)"
    printf 'shipped: debug: options:'; printf ' %q' "${args[@]}"; printf '\n'
  } >&2
fi

exec bash /shipped-push.sh "${args[@]}"
