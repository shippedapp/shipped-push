# Bitbucket Pipelines Pipe: Shipped push

Send the commits of a git tag to [Shipped](https://marketplace.atlassian.com/apps/3668205863), the Jira Cloud
app that shows which tickets really shipped in each release and tracks QA sign-off for them.

## YAML Definition

Add the following snippet to the script section of your `bitbucket-pipelines.yml` file:

```yaml
- pipe: shippedapp/shipped-push:1.1.0
  variables:
    SHIPPED_URL: $SHIPPED_URL
    SHIPPED_SECRET: $SHIPPED_SECRET
    COMPONENT: '<string>'
    # TAG_GLOB: '<string>' # Optional.
    # TAG: '<string>' # Optional.
    # PATHS: '<string>' # Optional.
    # BACKFILL: '<integer>' # Optional.
    # SKIP_PRERELEASE_BASE: '<boolean>' # Optional.
    # NO_AUTHORS: '<boolean>' # Optional.
    # STRICT: '<boolean>' # Optional.
    # DEBUG: '<boolean>' # Optional.
```

## Variables

| Variable              | Usage                                                                                              |
| --------------------- | -------------------------------------------------------------------------------------------------- |
| SHIPPED_URL (*)       | Ingest URL from Jira: Apps > Shipped > Settings. Store it as a secured repository variable.        |
| SHIPPED_SECRET (*)    | Ingest secret from the same page. Store it as a secured repository variable.                       |
| COMPONENT (*)         | Component name in Shipped, for example `api`.                                                      |
| TAG_GLOB              | Which tags belong to this component, for example `api@*`. Default: `v*`.                           |
| TAG                   | Tag to send. Default: the tag that started the pipeline.                                           |
| PATHS                 | Monorepo path filter, space separated: only commits that touch these paths are sent.               |
| BACKFILL              | Send the last N matching tags, oldest first, instead of one tag.                                   |
| SKIP_PRERELEASE_BASE  | Compute the range from the previous tag that is not a pre-release. Default: `false`.               |
| NO_AUTHORS            | Do not send author names. Default: `false`.                                                        |
| STRICT                | Fail the step when Shipped rejects the push. Default: `false`.                                     |
| DEBUG                 | Print the versions, the clone state and the options used. Default: `false`.                        |

_(*) = required variable._

## Details

Shipped builds each Jira release from your git tags instead of the Fix Version field. This pipe runs when a
tag is pushed, finds the previous tag of the same component, and sends the commits in between to your Jira
site. Shipped reads the ticket keys in them, shows the release in Jira and reports where the Fix Version
disagrees with what was tagged.

What is sent: commit SHA and parents, subject, the first 2,000 characters of the body, author name (leave it
out with `NO_AUTHORS`), dates, and the tag with its previous tag. Source code, diffs and author emails are
never sent. The request goes straight to your Jira site's Shipped ingest URL, signed with HMAC-SHA256. The
pipe needs no Bitbucket token.

A failed push never fails your release: the step warns and exits 0 unless `STRICT` is `true`. A missing
variable or an unknown tag exits 2. A pipeline for a tag that does not match `TAG_GLOB` sends nothing.

The pipe is a thin wrapper around [`shipped-push.sh`](https://github.com/shippedapp/shipped-push), which
also runs on any other CI.

## Prerequisites

- [Shipped](https://marketplace.atlassian.com/apps/3668205863) installed on your Jira Cloud site (free for
  up to 10 users).
- The ingest URL and secret from Jira: Apps > Shipped > Settings, saved as secured repository variables
  `SHIPPED_URL` and `SHIPPED_SECRET` (Repository settings > Repository variables).
- A full clone in the step that runs the pipe (`clone: depth: full`), so the previous tag is present.

## Examples

Basic example, run on every `v*` tag:

```yaml
pipelines:
  tags:
    'v*':
      - step:
          name: Shipped
          clone:
            depth: full
          script:
            - pipe: shippedapp/shipped-push:1.1.0
              variables:
                SHIPPED_URL: $SHIPPED_URL
                SHIPPED_SECRET: $SHIPPED_SECRET
                COMPONENT: 'api'
```

Monorepo example: tags like `api@1.4.0`, only commits under `services/api` and `libs/shared`, ranges computed
from the last final release:

```yaml
pipelines:
  tags:
    'api@*':
      - step:
          name: Shipped
          clone:
            depth: full
          script:
            - pipe: shippedapp/shipped-push:1.1.0
              variables:
                SHIPPED_URL: $SHIPPED_URL
                SHIPPED_SECRET: $SHIPPED_SECRET
                COMPONENT: 'api'
                TAG_GLOB: 'api@*'
                PATHS: 'services/api libs/shared'
                SKIP_PRERELEASE_BASE: 'true'
```

Import the last 20 releases once, from a custom pipeline you start by hand:

```yaml
pipelines:
  custom:
    shipped-backfill:
      - step:
          clone:
            depth: full
          script:
            - pipe: shippedapp/shipped-push:1.1.0
              variables:
                SHIPPED_URL: $SHIPPED_URL
                SHIPPED_SECRET: $SHIPPED_SECRET
                COMPONENT: 'api'
                BACKFILL: '20'
```

## Support

Email [support@shipped-app.dev](mailto:support@shipped-app.dev) or see https://shipped-app.dev/support.html.
The setup guide is at https://shipped-app.dev/guide.html.

If you're reporting an issue, please include:

- the version of the pipe
- relevant logs and error messages (run the step with `DEBUG: 'true'`)
- steps to reproduce

## License

Copyright (c) 2026 Shipped. MIT licensed, see the [LICENSE](LICENSE) file.
