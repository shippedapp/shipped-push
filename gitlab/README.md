# shipped-push

A GitLab CI/CD component that sends the commits of a git tag to
[Shipped](https://marketplace.atlassian.com/apps/3668205863), the Jira Cloud app that shows which tickets
really shipped in each release and tracks QA sign-off for them.

Shipped builds each Jira release from your git tags instead of the Fix Version field. When a tag is pushed,
the job finds the previous tag of the same component and sends the commits in between to your Jira site.
Shipped reads the ticket keys in them, shows the release in Jira and reports where the Fix Version disagrees
with what was tagged.

## Components

### shipped-push

Add it to `.gitlab-ci.yml`:

```yaml
include:
  - component: $CI_SERVER_FQDN/shippedapp/shipped-push/shipped-push@1.1.0
    inputs:
      component: api
```

Then add two CI/CD variables under Settings > CI/CD > Variables, both masked: `SHIPPED_URL` and
`SHIPPED_SECRET`, copied from Jira: Apps > Shipped > Settings. If you mark them as protected, protect your
release tags too (Settings > Repository > Protected tags), or tag pipelines will not see them.

The job is called `shipped`, runs in the `deploy` stage and only in tag pipelines. If your pipeline defines
its own `stages` without `deploy`, pass `stage`. The inputs are listed on the component's page in the CI/CD
Catalog. The ones you are most likely to need:

```yaml
include:
  - component: $CI_SERVER_FQDN/shippedapp/shipped-push/shipped-push@1.1.0
    inputs:
      component: api
      tag_glob: 'api@*'                      # which tags belong to this component (default v*)
      paths: 'services/api libs/shared'      # monorepo: only commits that touch these paths
      skip_prerelease_base: true             # ranges from the last final release
      stage: release                         # one of your stages (default deploy)
```

For several components in one repository, include the component once per component and give each job its
own `job_name`.

To import releases you already have, run the script once from your machine:
`bash shipped-push.sh --component api --backfill 20`.

## What is sent

Commit SHA and parents, subject, the first 2,000 characters of the body, author name (leave it out with
`no_authors: true`), dates, and the tag with its previous tag. Source code, diffs and author emails are never
sent. The request goes straight to your Jira site's Shipped ingest URL, signed with HMAC-SHA256. The job
needs no GitLab token.

## Behaviour

- A failed push never fails your release: the job warns and passes unless `strict: true`. A missing variable
  or an unknown tag fails the job with exit code 2.
- A pipeline for a tag that does not match `tag_glob` sends nothing.
- Avoid `stage: .post` (or `.pre`) unless other jobs of yours run on tags: GitLab does not start a pipeline
  that has only `.pre` and `.post` jobs, so nothing would be sent and nothing would fail.
- The job clones the full history (`GIT_DEPTH: 0`), because the previous tag has to be in the clone.
- The job downloads `shipped-push.sh` from this project at the same commit as the component, so pinning the
  component to a version or a commit SHA pins the script too.
- The default image is Alpine, and the job installs bash, git, curl, openssl and jq in it. To avoid the
  install, pass an `image` that already has them.

## Self-managed GitLab

Components can only be included from the same GitLab instance. On a self-managed instance, either mirror
this project to the same path (`shippedapp/shipped-push`), or run the script directly as described at
https://github.com/shippedapp/shipped-push.

## Support

Email [support@shipped-app.dev](mailto:support@shipped-app.dev) or see https://shipped-app.dev/support.html.
The setup guide is at https://shipped-app.dev/guide.html.

## License

MIT, see [LICENSE](LICENSE).
