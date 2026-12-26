# BlastoSpec enforcement

BlastoSpec files use the `.blastospec` extension by default. The checks also read older `.json` spec files.

`python3 scripts/blastospec_coverage.py` runs these checks:

1. `coverage_check`: scans API routes, CLI commands and screens in the code and reports any that the repo's BlastoSpec does not list.
2. `require_spec`: reports a repo with no BlastoSpec file, or a CLAUDE.md or AGENTS.md that does not point at it.
3. `cross_repo`: reports an endpoint this repo's BlastoSpec consumes when the service that serves it does not list that endpoint. It needs sibling checkouts: pass `--repos DIR` or set `BLASTOSPEC_REPOS_DIR`.
4. `scheduled_review`: the same drift scan, used by the daily Core spec review (`scripts/blastospec_review.py`). When it is not off and drift is found, the review opens a pull request with `docs/blastospec-drift.md`. It never merges.
5. `pr_reminder`: reports a missing pull request template, or one that does not ask whether the BlastoSpec was updated.

Each check is `off`, `warn` or `required`. A `warn` check prints its findings and passes. A `required` check fails when it finds a gap. A check with no setting defaults to `warn`.

In this repository `coverage_check` and `require_spec` are `required`, so the check fails when the scan finds an unlisted route or the spec is missing. Update the BlastoSpec in the same change. The other checks are `warn`.

The scan does not yet recognize this app's Dart calls, such as `client.call('/home')`, or screens under `lib/screens/`. Review those against the BlastoSpec by hand.

Routes are also read from `.blasto` files. Comments and top-level `test(...)` assertions in them are ignored, so a commented-out route does not need a spec entry.

`python3 scripts/test_blastospec_coverage.py` tests the check itself against temporary fixtures. The workflow runs it first. Only the coverage step that follows decides whether gaps in this repository fail CI.

## Settings

The repository setting is `blastospec.enforcement.json` in the repo root. It is committed, so it works the same on GitHub, Bitbucket and Origin.

```json
{
  "coverage_check": "required",
  "require_spec": "required",
  "cross_repo": "warn",
  "scheduled_review": "warn",
  "pr_reminder": "warn"
}
```

A repository variable overrides the file, so setting one to `warn` or `off` relaxes a required check. The names are listed below.

- GitHub: Settings, Secrets and variables, Actions, Variables. The workflow passes each variable to the check.
- Bitbucket: Repository settings, Pipelines, Repository variables. Pipelines exposes them as environment variables.
- Origin: if the repository has no variables, change the committed file.

Variable names: `BLASTOSPEC_COVERAGE_CHECK`, `BLASTOSPEC_REQUIRE_SPEC`, `BLASTOSPEC_CROSS_REPO`, `BLASTOSPEC_SCHEDULED_REVIEW`, `BLASTOSPEC_PR_REMINDER`.
