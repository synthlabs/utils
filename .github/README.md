# Utils submodule propagation

The updater advances the utils submodule on the `main` branch of each repository in
[the consumer registry](utils-consumers.json). It creates a normal commit changing
only the utils gitlink. The workflow keeps existing consumer CI and release triggers.

## Consumer setup

Each registered repository must have a utils submodule and this committed configuration:

```ini
[submodule "utils"]
    path = utils
    url = https://github.com/synthlabs/utils.git
    branch = main
```

Ordinary checkouts use the committed SHA. `branch = main` selects the upstream branch
for remote updates; it does not make builds float to a newer commit or attach local
worktrees to main. See [Git's submodule documentation](https://git-scm.com/docs/git-submodule).

To onboard a repository, add its submodule and configuration first, then add it to
the registry and the App installation. Pepo.chat is enrolled without an application
code migration. For a consumer with required status checks on `main`, grant the
updater App an `Always allow` bypass on a ruleset scoped to those checks.

To wait for downstream CI, replace the consumer's registry string with an entry
containing `repository` and `ci`. Set `ci.workflow` to the workflow filename and
`ci.jobs` to the exact job names reported on a `main` push. Pepo's entry uses the
four validation jobs in `publish-release.yml`.

## Validate and operate

Run the repeatable offline tests:

```sh
node --test scripts/update-utils-submodules.test.mjs
```

Inspect current consumers locally using existing `gh` authentication:

```sh
node scripts/update-utils-submodules.mjs --dry-run
```

This mode makes only GET requests, including one workflow-run and job lookup per
opted-in consumer to verify CI access. Local invocations default to dry run.
Live writes require `--write`, the App token in `GH_TOKEN`, and the App slug in
`UTILS_UPDATER_APP_SLUG`.

Every push to utils/main, pull request targeting main, and manual updater dispatch
runs the full Windows, Ubuntu, and macOS verification matrix, including changes
outside translation files. The update job depends on successful verification on all
three platforms; failed, skipped, or cancelled verification blocks propagation.
The updater tests must also pass before an App token is created.

Successful main runs propagate the exact commit verified by that run. Verification
and updater checkouts are pinned to the run's commit SHA; the updater passes that
SHA through `--target-sha`. If main advances during verification, that newer commit
is not substituted for the verified snapshot.

Writing runs, including verification and downstream CI polling, are serialized
without canceling an active run. Superseded pending runs can coalesce. Dry runs
use a separate concurrency group. The translation workflow also remains
available for standalone manual verification without propagation.

Manual dispatch defaults to dry run and runs verification before inspecting consumers:

```sh
gh workflow run update-utils.yml --repo synthlabs/utils --ref main -f dry_run=true
```

Retry writes explicitly:

```sh
gh workflow run update-utils.yml --repo synthlabs/utils --ref main -f dry_run=false
```

The updater skips identical or newer pins, rejects divergent histories, and retries
consumer main races up to three times with fast-forward-only updates. Individual
consumer failures do not prevent attempts for other consumers. The run summary shows
previous and resulting SHAs, statuses, commit links, and errors. Any failed consumer
fails the run.

For each opted-in consumer, the updater gives the configured jobs up to 30 minutes
to pass on the exact commit it pushed to `main`. Pepo packaging and release jobs
are outside that gate. On CI failure, use the run link in the summary to rerun the
consumer's checks, then rerun the utils update. If the target pin is still current,
the updater finds the original App commit and reads the latest result for each
required job. If the consumer already pins a newer utils revision, the old update
is superseded.

For the Pepo rollout, run the workflow in dry-run mode on `utils/main` and verify
that its summary reports `access verified` for Pepo. Then add `synth-utils-updater`
(App ID `5338680`) to Pepo's `Required PR validation` ruleset in `Always allow`
mode, and dispatch a write run. GitHub can reject the automatic Pepo update from
the rollout commit while the bypass is pending.

To stop future propagation, disable the workflow in GitHub Actions. Published
gitlinks stay in place when downstream CI fails.
