# shipped-push: Jira release tracking from git tags

Sends the commits of a git tag range to **[Shipped](https://marketplace.atlassian.com/apps/3668205863)**,
the Jira Cloud app that shows which tickets really shipped in each release, built from your git tags
rather than the Fix Version field, with QA sign-off per ticket and a report of where Jira disagrees.

[![Shipped: the release matrix in Jira (one-minute video)](https://shipped-app.dev/assets/video-poster.jpg)](https://youtu.be/6gpF0WBCS7A)

Works with any git host and any CI. No GitHub/GitLab/Bitbucket tokens: your CI pushes to your Jira
site's Shipped ingest URL, signed with HMAC-SHA256.

| CI                  | Use                                                                                  |
| ------------------- | ------------------------------------------------------------------------------------ |
| GitHub Actions      | this action, `shippedapp/shipped-push@v1` (below)                                    |
| Bitbucket Pipelines | the pipe [`shippedapp/shipped-push`](https://bitbucket.org/shippedapp/shipped-push)  |
| GitLab CI           | the component [`shippedapp/shipped-push`](https://gitlab.com/shippedapp/shipped-push) |
| Anything else       | the script, `shipped-push.sh` (below)                                                |

## What is sent

Commit SHA and parents, subject, the first 2,000 characters of the body, author name (omit with
`--no-authors`), dates, and the tag plus previous tag. **Never** source code, diffs or author emails.

## GitHub Actions

Install Shipped on your Jira site (free for up to 10 users), copy the ingest URL and secret from
Jira: Apps > Shipped > Settings into the repository secrets `SHIPPED_URL` and `SHIPPED_SECRET`, then
save this as `.github/workflows/shipped.yml`:

```yaml
name: Shipped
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

| Input                  | Meaning                                                                    |
| ---------------------- | -------------------------------------------------------------------------- |
| `component` (required) | Component name in Shipped, for example `api`.                              |
| `url` (required)       | Ingest URL from Shipped's settings. Keep it in a secret.                   |
| `secret` (required)    | Ingest secret from Shipped's settings. Keep it in a secret.                |
| `tag-glob`             | Which tags belong to this component, for example `api@*`. Default `v*`.    |
| `tag`                  | Tag to send. Default: the pushed tag.                                      |
| `paths`                | Monorepo path filter, space separated.                                     |
| `backfill`             | Send the last N matching tags instead of one.                              |
| `skip-prerelease-base` | Compute ranges from the previous tag that is not a pre-release.            |
| `no-authors`           | Do not send author names.                                                  |
| `strict`               | Fail the job if Shipped rejects the push. By default it warns and passes.  |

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
- A CI run for a tag that does not match `--tag-glob` sends nothing, so one pipeline can serve several
  tag families of a monorepo.
- Shallow clones are unshallowed automatically.
- Ranges are capped at 5,000 commits (marked truncated) and split into ≤800 KB parts.
- Exit 0 even if Shipped rejects the push (your release is never blocked); `--strict` exits 1.
  Configuration errors (missing URL/secret/component, unknown tag) exit 2.

## In this repository

`shipped-push.sh` and `action.yml` are the script and the GitHub Action. `bitbucket/` and `gitlab/` are
the sources of the Bitbucket Pipe and the GitLab CI/CD component. `docs/` is the website,
[shipped-app.dev](https://shipped-app.dev). Support: support@shipped-app.dev.
