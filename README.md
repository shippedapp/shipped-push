# shipped-push

Sends the commits of a git tag range to **Shipped**, the Jira Cloud app that shows what actually
shipped in each release, built from your git tags rather than the Fix Version field.

Works with any git host and any CI. No GitHub/GitLab tokens: your CI pushes to your Jira site's
Shipped ingest URL, signed with HMAC-SHA256.

## What is sent

Commit SHA and parents, subject, the first 2,000 characters of the body, author name (omit with
`--no-authors`), dates, and the tag plus previous tag. **Never** source code, diffs or author emails.

## GitHub Actions

```yaml
on:
  push:
    tags: ['v*']
jobs:
  shipped:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with: { fetch-depth: 0 }
      - uses: shippedapp/shipped-push@v1
        with:
          component: api
          url: ${{ secrets.SHIPPED_URL }}
          secret: ${{ secrets.SHIPPED_SECRET }}
```

## Any CI / local

```bash
export SHIPPED_URL=... SHIPPED_SECRET=...
bash shipped-push.sh --component api --tag-glob 'v*'              # the tag at HEAD / from CI env
bash shipped-push.sh --component api --backfill 20                # import your last 20 tags
bash shipped-push.sh --component api --out-dir /tmp/preview        # dry run: write JSON, send nothing
```

Requires bash, git, curl, openssl, jq ≥ 1.6. Run `bash shipped-push.sh --help` for all options.

## Behaviour

- Previous tag = the nearest *ancestor* tag matching `--tag-glob`, so hotfix branches get correct ranges.
- Shallow clones are unshallowed automatically.
- Ranges are capped at 5,000 commits (marked truncated) and split into ≤800 KB parts.
- Exit 0 even if Shipped rejects the push (your release is never blocked); `--strict` exits 1.
  Configuration errors (missing URL/secret/component, unknown tag) exit 2.
