#!/usr/bin/env bash
# shipped-push: send the commits of a git tag range to Shipped (git-tag release tracking for Jira).
#
# Requires: bash, git, curl, openssl, jq (1.6+).
# Sends: commit sha/parents, subject, body (first 2,000 chars), author name (optional), dates,
#        tag + previous tag. Never source code, diffs or author emails.
#
# Exit codes: 0 = sent (or server problem in non-strict mode), 1 = failed in --strict mode,
#             2 = configuration error (missing component/URL/secret, not a git repo, bad tag).
set -euo pipefail

SHIPPED_PUSH_VERSION="1.1.0"

usage() {
  cat <<'EOF'
Usage: shipped-push.sh --component NAME [options]

Required (flag or environment variable):
  --component NAME          Component name in Shipped (SHIPPED_COMPONENT)
  --url URL                 Ingest URL from Shipped settings (SHIPPED_URL)
  --secret SECRET           Ingest secret from Shipped settings (SHIPPED_SECRET)

Options:
  --tag TAG                 Tag to send (default: detected from CI, else the tag at HEAD)
  --tag-glob GLOB           Which tags belong to this component (default: v*), e.g. 'api@*'
  --paths "P1 P2"           Monorepo: only commits touching these paths
  --backfill N              Send the last N matching tags (oldest first) instead of one tag
  --skip-prerelease-base    Compute ranges from the previous non-pre-release tag
  --no-authors              Do not send author names
  --repo-url URL            Repository web URL (default: detected)
  --commit-url-template T   e.g. https://github.com/acme/api/commit/{sha} (default: detected)
  --max-commits N           Cap per tag range (default 5000)
  --strict                  Exit 1 when Shipped rejects the push (default: warn, exit 0)
  --out-dir DIR             Dry run: write the JSON payloads to DIR, send nothing
  --version                 Print the script version
  -h, --help                Show this help
EOF
}

COMPONENT="${SHIPPED_COMPONENT:-}"
URL="${SHIPPED_URL:-}"
SECRET="${SHIPPED_SECRET:-}"
TAG=""
TAG_GLOB="v*"
PATHS=""
BACKFILL=""
SKIP_PRE=0
NO_AUTHORS=0
REPO_URL=""
COMMIT_TPL=""
MAX_COMMITS=5000
MAX_PART_BYTES="${SHIPPED_MAX_PART_BYTES:-800000}"
STRICT=0
OUT_DIR=""

log() { printf 'shipped: %s\n' "$*" >&2; }
warn() {
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then printf '::warning title=Shipped::%s\n' "$*" >&2; else printf 'shipped: WARNING: %s\n' "$*" >&2; fi
}
die_config() {
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then printf '::error title=Shipped::%s\n' "$*" >&2; else printf 'shipped: ERROR: %s\n' "$*" >&2; fi
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --component) COMPONENT="${2:-}"; shift 2 ;;
    --url) URL="${2:-}"; shift 2 ;;
    --secret) SECRET="${2:-}"; shift 2 ;;
    --tag) TAG="${2:-}"; shift 2 ;;
    --tag-glob) TAG_GLOB="${2:-}"; shift 2 ;;
    --paths) PATHS="${2:-}"; shift 2 ;;
    --backfill) BACKFILL="${2:-}"; shift 2 ;;
    --skip-prerelease-base) SKIP_PRE=1; shift ;;
    --no-authors) NO_AUTHORS=1; shift ;;
    --repo-url) REPO_URL="${2:-}"; shift 2 ;;
    --commit-url-template) COMMIT_TPL="${2:-}"; shift 2 ;;
    --max-commits) MAX_COMMITS="${2:-}"; shift 2 ;;
    --strict) STRICT=1; shift ;;
    --out-dir) OUT_DIR="${2:-}"; shift 2 ;;
    --version) echo "$SHIPPED_PUSH_VERSION"; exit 0 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die_config "unknown option: $1" ;;
  esac
done

# ---------- validation ----------
for bin in git jq; do command -v "$bin" >/dev/null 2>&1 || die_config "'$bin' is required but not installed"; done
if [ -z "$OUT_DIR" ]; then
  for bin in curl openssl; do command -v "$bin" >/dev/null 2>&1 || die_config "'$bin' is required but not installed"; done
fi
[ -n "$COMPONENT" ] || die_config "--component (or SHIPPED_COMPONENT) is required"
case "$COMPONENT" in [A-Za-z0-9]*) ;; *) die_config "component must start with a letter or digit" ;; esac
[[ "$MAX_COMMITS" =~ ^[0-9]+$ ]] || die_config "--max-commits must be a number"
[ -z "$BACKFILL" ] || [[ "$BACKFILL" =~ ^[1-9][0-9]*$ ]] || die_config "--backfill must be a positive number"
if [ -z "$OUT_DIR" ]; then
  [ -n "$URL" ] || die_config "SHIPPED_URL is not set (copy it from Jira: Apps > Shipped > Settings)"
  [ -n "$SECRET" ] || die_config "SHIPPED_SECRET is not set (generate it in Jira: Apps > Shipped > Settings)"
  case "$URL" in
    https://*) ;;
    http://127.0.0.1:*|http://localhost:*) ;; # local testing only
    *) die_config "SHIPPED_URL must start with https://" ;;
  esac
fi
git rev-parse --git-dir >/dev/null 2>&1 || die_config "not inside a git repository"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# ---------- environment detection ----------
detect_ci() {
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then echo "github-actions"
  elif [ -n "${GITLAB_CI:-}" ]; then echo "gitlab-ci"
  elif [ -n "${BITBUCKET_BUILD_NUMBER:-}" ]; then echo "bitbucket-pipelines"
  elif [ -n "${JENKINS_URL:-}" ]; then echo "jenkins"
  elif [ -n "${TF_BUILD:-}" ]; then echo "azure-pipelines"
  elif [ -n "${CIRCLECI:-}" ]; then echo "circleci"
  elif [ -n "${CI:-}" ]; then echo "ci"
  else echo "local"
  fi
}

detect_run_url() {
  if [ -n "${GITHUB_RUN_ID:-}" ]; then echo "${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID}"
  elif [ -n "${CI_JOB_URL:-}" ]; then echo "$CI_JOB_URL"
  elif [ -n "${BITBUCKET_BUILD_NUMBER:-}" ] && [ -n "${BITBUCKET_REPO_FULL_NAME:-}" ]; then echo "https://bitbucket.org/${BITBUCKET_REPO_FULL_NAME}/pipelines/results/${BITBUCKET_BUILD_NUMBER}"
  elif [ -n "${BUILD_URL:-}" ]; then echo "$BUILD_URL"
  elif [ -n "${BUILD_BUILDID:-}" ] && [ -n "${SYSTEM_COLLECTIONURI:-}" ]; then echo "${SYSTEM_COLLECTIONURI}${SYSTEM_TEAMPROJECT:-}/_build/results?buildId=${BUILD_BUILDID}"
  elif [ -n "${CIRCLE_BUILD_URL:-}" ]; then echo "$CIRCLE_BUILD_URL"
  fi
}

# Web URL of the repository, without credentials.
detect_repo_url() {
  if [ -n "${GITHUB_REPOSITORY:-}" ]; then echo "${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY}"; return; fi
  if [ -n "${CI_PROJECT_URL:-}" ]; then echo "$CI_PROJECT_URL"; return; fi
  # Bitbucket Pipelines clones through a proxy, so the remote there is an http:// address.
  if [ -n "${BITBUCKET_BUILD_NUMBER:-}" ] && [ -n "${BITBUCKET_REPO_FULL_NAME:-}" ]; then echo "https://bitbucket.org/${BITBUCKET_REPO_FULL_NAME}"; return; fi
  local remote
  remote="$(git remote get-url origin 2>/dev/null || true)"
  [ -n "$remote" ] || return 0
  case "$remote" in
    git@*:*|ssh://*|http://*|https://*) ;;
    *) return 0 ;;
  esac
  # git@host:org/repo.git -> https://host/org/repo ; ssh://git@host:22/org/repo -> https://host/org/repo
  # and strip credentials from https://user:token@host/... URLs
  remote="$(printf '%s' "$remote" | sed -E \
    -e 's#^git@([^:]+):#https://\1/#' \
    -e 's#^ssh://([^@/]+@)?([^:/]+)(:[0-9]+)?/#https://\2/#' \
    -e 's#^(https?://)[^/@]+@#\1#' \
    -e 's#\.git$##')"
  printf '%s\n' "$remote"
}

commit_template_for() {
  local url="$1"
  case "$url" in
    https://github.com/*|https://*github*) echo "$url/commit/{sha}" ;;
    https://*gitlab*) echo "$url/-/commit/{sha}" ;;
    https://bitbucket.org/*) echo "$url/commits/{sha}" ;;
    https://dev.azure.com/*|https://*.visualstudio.com/*) echo "$url/commit/{sha}" ;;
  esac
}

detect_tag() {
  if [ "${GITHUB_REF_TYPE:-}" = "tag" ] && [ -n "${GITHUB_REF_NAME:-}" ]; then echo "$GITHUB_REF_NAME"
  elif [ -n "${CI_COMMIT_TAG:-}" ]; then echo "$CI_COMMIT_TAG"
  elif [ -n "${BITBUCKET_TAG:-}" ]; then echo "$BITBUCKET_TAG"
  elif [ -n "${TAG_NAME:-}" ]; then echo "$TAG_NAME"
  elif [[ "${BUILD_SOURCEBRANCH:-}" == refs/tags/* ]]; then echo "${BUILD_SOURCEBRANCH#refs/tags/}"
  elif [ -n "${CIRCLE_TAG:-}" ]; then echo "$CIRCLE_TAG"
  else git describe --tags --exact-match --match "$TAG_GLOB" HEAD 2>/dev/null || true
  fi
}

CI_NAME="$(detect_ci)"
RUN_URL="$(detect_run_url || true)"
[ -n "$REPO_URL" ] || REPO_URL="$(detect_repo_url || true)"
[ -n "$COMMIT_TPL" ] || COMMIT_TPL="$(commit_template_for "$REPO_URL" || true)"

# ---------- history ----------
SHALLOW=0
if [ "$(git rev-parse --is-shallow-repository 2>/dev/null || echo false)" = "true" ]; then
  log "shallow clone detected, fetching full history and tags"
  if ! git fetch --unshallow --tags --quiet 2>/dev/null; then
    warn "could not unshallow the clone; ranges may be incomplete. Use fetch-depth: 0 (GitHub), GIT_DEPTH: 0 (GitLab) or clone depth: full (Bitbucket)."
    SHALLOW=1
  fi
fi

# ---------- one tag ----------
OVERALL=0

send_part() {
  local file="$1" key="$2" idx="$3" total="$4"
  local ts sig code
  ts="$(date +%s)"
  sig="$({ printf '%s.' "$ts"; cat "$file"; } | openssl dgst -sha256 -hmac "$SECRET" -r | cut -d' ' -f1)"
  code="$(curl -sS -o "$TMP/response" -w '%{http_code}' --max-time 60 --retry 3 --retry-delay 2 \
    -X POST \
    -H 'Content-Type: application/json' \
    -H "X-Shipped-Timestamp: $ts" \
    -H "X-Shipped-Signature: v1=$sig" \
    -H "User-Agent: shipped-push/$SHIPPED_PUSH_VERSION" \
    --data-binary @"$file" "$URL" 2>"$TMP/curl.err")" || code="000"
  local where="(part $((idx + 1))/$total, key $key)"
  case "$code" in
    202) return 0 ;;
    400) warn "Shipped rejected the payload $where. See Jira: Apps > Shipped > Settings > Ingest log." ;;
    401) warn "Signature rejected $where. SHIPPED_SECRET is wrong, revoked, or was rotated more than 24 h ago." ;;
    404) warn "Ingest URL not found $where. Check SHIPPED_URL; the app may have been uninstalled." ;;
    405) warn "Method not allowed $where. Check SHIPPED_URL." ;;
    409) warn "Timestamp rejected $where. This machine's clock is more than 5 minutes off." ;;
    413) warn "Payload too large $where. Update shipped-push.sh." ;;
    000) warn "Could not reach Shipped $where: $(head -c 300 "$TMP/curl.err")" ;;
    *) warn "Shipped returned HTTP $code $where. Try again later." ;;
  esac
  return 1
}

push_tag() {
  local tag="$1"
  git rev-parse -q --verify "refs/tags/$tag" >/dev/null || git fetch --quiet origin "refs/tags/$tag:refs/tags/$tag" 2>/dev/null || true
  git rev-parse -q --verify "refs/tags/$tag" >/dev/null || die_config "tag '$tag' does not exist in this clone"

  local sha date prev="" range truncated=false
  sha="$(git rev-list -n 1 "refs/tags/$tag")"
  date="$(git for-each-ref --format='%(creatordate:iso-strict)' "refs/tags/$tag")"

  local describe_args=(--tags --abbrev=0 --match "$TAG_GLOB")
  if [ "$SKIP_PRE" = "1" ]; then describe_args+=(--exclude "${TAG_GLOB}-*"); fi
  if git rev-parse -q --verify "$sha^" >/dev/null 2>&1; then
    prev="$(git describe "${describe_args[@]}" "$sha^" 2>/dev/null || true)"
  fi

  if [ -n "$prev" ]; then range="refs/tags/$prev..$sha"; else range="$sha"; fi

  local log_args=(log --no-color --format='%H%x1f%P%x1f%an%x1f%aI%x1f%s%x1f%b%x1e' -n "$((MAX_COMMITS + 1))" "$range")
  if [ -n "$PATHS" ]; then
    # shellcheck disable=SC2206
    local paths_arr=($PATHS)
    log_args+=(-- "${paths_arr[@]}")
  fi
  git "${log_args[@]}" > "$TMP/log.raw"

  jq -R -s --argjson noauth "$NO_AUTHORS" '
    split("\u001e")
    | map(sub("^\n+"; ""))
    | map(select(length > 0))
    | map(split("\u001f"))
    | map({
        sha: .[0],
        parents: ((.[1] // "") | split(" ") | map(select(length > 0))),
        authorName: (if $noauth == 1 then null else (.[2] // "")[0:200] end),
        authoredAt: (.[3] // null),
        subject: ((.[4] // "")[0:1000]),
        body: ((.[5] // "") | sub("\n+$"; "") | .[0:2000]),
        isMerge: (((.[1] // "") | split(" ") | map(select(length > 0)) | length) > 1)
      })
  ' "$TMP/log.raw" > "$TMP/commits.all.json"

  local count
  count="$(jq 'length' "$TMP/commits.all.json")"
  if [ "$count" -gt "$MAX_COMMITS" ]; then
    truncated=true
    jq --argjson n "$MAX_COMMITS" '.[0:$n]' "$TMP/commits.all.json" > "$TMP/commits.json"
    count="$MAX_COMMITS"
    warn "$tag: range has more than $MAX_COMMITS commits; sending the newest $MAX_COMMITS. Backfill from a later tag for a complete history."
  else
    mv "$TMP/commits.all.json" "$TMP/commits.json"
  fi
  if [ -z "$prev" ] && [ "$SHALLOW" = "1" ]; then truncated=true; fi
  [ -n "$prev" ] || log "$tag: no previous tag matching '$TAG_GLOB'; sending the full history up to this tag"

  # Pack commits into parts by UTF-8 byte size (each part is stored as one row server-side).
  jq -c --argjson max "$MAX_PART_BYTES" --argjson maxn 1000 '
    reduce .[] as $c ({parts: [[]], size: 0};
      ($c | tojson | utf8bytelength) as $s
      | if ((.size + $s > $max) or ((.parts[-1] | length) >= $maxn)) and ((.parts[-1] | length) > 0)
        then .parts += [[$c]] | .size = $s
        else .parts[-1] += [$c] | .size += $s
        end)
    | .parts' "$TMP/commits.json" > "$TMP/parts.json"
  local total key
  total="$(jq 'length' "$TMP/parts.json")"
  key="${COMPONENT}:${tag}:${sha:0:12}"

  jq -n \
    --arg component "$COMPONENT" --arg tagGlob "$TAG_GLOB" \
    --arg repoUrl "$REPO_URL" --arg tpl "$COMMIT_TPL" \
    --arg tag "$tag" --arg sha "$sha" --arg date "$date" \
    --arg prev "$prev" --arg prevSha "$( [ -n "$prev" ] && git rev-list -n 1 "refs/tags/$prev" || true)" \
    --argjson truncated "$truncated" \
    --arg ci "$CI_NAME" --arg runUrl "$RUN_URL" --arg version "$SHIPPED_PUSH_VERSION" \
    --arg key "$key" --argjson total "$total" '
    {
      schemaVersion: 1,
      component: $component,
      tagGlob: $tagGlob,
      repo: { url: (if $repoUrl == "" then null else $repoUrl end), commitUrlTemplate: (if $tpl == "" then null else $tpl end) },
      tag: { name: $tag, sha: $sha, date: (if $date == "" then null else $date end) },
      previousTag: (if $prev == "" then null else { name: $prev, sha: $prevSha } end),
      truncated: $truncated,
      pullRequests: [],
      source: { ci: $ci, runUrl: (if $runUrl == "" then null else $runUrl end), scriptVersion: $version },
      batch: { index: 0, total: $total, idempotencyKey: $key }
    }' > "$TMP/meta.json"

  local i=0 failed=0
  while [ "$i" -lt "$total" ]; do
    local file="$TMP/part.$i.json"
    # -j: no trailing newline. Atlassian's edge strips it, which would break the signature.
    jq -j -c --argjson i "$i" --slurpfile meta "$TMP/meta.json" \
      '$meta[0] + {commits: .[$i], batch: ($meta[0].batch + {index: $i})}' "$TMP/parts.json" > "$file"
    if [ -n "$OUT_DIR" ]; then
      mkdir -p "$OUT_DIR"
      cp "$file" "$OUT_DIR/$(printf '%s' "${COMPONENT}_${tag}" | tr -c 'A-Za-z0-9._-' '_').part$i.json"
    elif ! send_part "$file" "$key" "$i" "$total"; then
      failed=1
      break
    fi
    i=$((i + 1))
  done

  if [ "$failed" = "1" ]; then
    OVERALL=1
    return 0
  fi
  if [ -n "$OUT_DIR" ]; then
    log "$tag: wrote $total part(s), $count commit(s), previous tag: ${prev:-none} (dry run)"
  else
    log "$tag: sent $count commit(s) in $total part(s), previous tag: ${prev:-none}, key $key"
  fi
}

# ---------- main ----------
if [ -n "$BACKFILL" ]; then
  mapfile -t TAGS < <(git -c versionsort.suffix=- tag --list "$TAG_GLOB" --sort=v:refname | tail -n "$BACKFILL")
  [ "${#TAGS[@]}" -gt 0 ] || die_config "no tags match '$TAG_GLOB'"
  log "backfilling ${#TAGS[@]} tag(s) for component '$COMPONENT'"
  for t in "${TAGS[@]}"; do push_tag "$t"; done
else
  if [ -z "$TAG" ]; then
    TAG="$(detect_tag)"
    [ -n "$TAG" ] || die_config "no tag given and none detected at HEAD matching '$TAG_GLOB'. Pass --tag or run on a tag build."
    # A tag build for some other family of tags (another component of a monorepo) is not ours to send.
    # shellcheck disable=SC2053
    if [[ "$TAG" != $TAG_GLOB ]]; then
      log "tag '$TAG' does not match '$TAG_GLOB'; nothing to send"
      exit 0
    fi
  fi
  push_tag "$TAG"
fi

if [ "$OVERALL" != "0" ]; then
  if [ "$STRICT" = "1" ]; then exit 1; fi
  warn "not all data reached Shipped; your release is not affected (use --strict to fail the build instead)"
fi
exit 0
