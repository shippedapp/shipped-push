# Changelog

## v1.1.0 (2026-12-25)

- New: a Bitbucket Pipe (`shippedapp/shipped-push` on Bitbucket) and a GitLab CI/CD component
  (`shippedapp/shipped-push` on GitLab.com), both thin wrappers around the same script.
- A CI run for a tag that does not match `--tag-glob` now sends nothing and exits 0. Before, the tag was
  sent with a wrong range. A tag passed with `--tag` is always sent.
- Bitbucket Pipelines: the repository address is now sent as `https://bitbucket.org/...`, so commit links
  work without `--commit-url-template`.
- The GitHub Action is renamed to "Shipped: Jira release tracking from git tags" for the GitHub
  Marketplace. `uses: shippedapp/shipped-push@v1` is unchanged.

## v1.0.0 (2026-11-13)

- First release of shipped-push and the GitHub Action.
