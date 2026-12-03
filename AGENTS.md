# Agent instructions

Follow the human docs. They apply to you, and this file does not repeat them.

- `CONTRIBUTING.md`: code style, PR titles and labels, tests for every change.
- `lute/cli/commands/lint/README.MD`, "Contributing to `lute lint`": where lint code lives, useful helpers, adding a rule, autofixes, engine behaviour, tests, and the checks under "Before you open the PR".

## What agents skip

- Run that check list yourself, with the lute you just built, from the repo root. `$LUTE test` already runs every test. Rebuild before testing a change under `lute/std` or `lute/cli`, because the tests run the built executable.
- For every new test, revert the fix, run the test, see it fail, then restore the fix. Say in the PR that you did.
- After `$LUTE test snapshots -u`, read each new or changed `.snap` before keeping it.
- Report the results as they are. If a check fails or you skipped one, say so.
- Do only what was asked. No drive-by refactors, renames, or reformatting. A gap you did not cause goes in the PR description, not the diff.
- Before opening the PR, reread the diff and delete stray lines, debugging leftovers, and comments you added along the way.
- The PR description says what changed for users, how it was tested, and what was left out on purpose.
