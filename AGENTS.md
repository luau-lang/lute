# Agent instructions

Read these first. They are the project's rules for humans and they apply to you:

- `CONTRIBUTING.md`: code style, PR titles and labels, tests for every change.
- `lute/cli/commands/lint/README.MD`, section "Contributing to `lute lint`": where the lint code lives, the shared helpers, adding a rule, autofixes, what the engine must keep, and tests.

That guide is the source of truth for `lute lint`. Do not invent a second process. What follows is only what agents get wrong more often than people do.

## Build and verify

Run every check yourself with the lute you just built, from the repo root. CI blocks merging on all of them:

```sh
LUTE=$(lute tools/luthier.luau build Lute.CLI --which)
$LUTE test --verbose
$LUTE test snapshots
$LUTE lint -v .
$LUTE format -c -v .
stylua --check . .lute
$LUTE check <changed .luau files>
```

- Rebuild before testing a change under `lute/std` or `lute/cli`. The tests run the built executable, so a stale build passes or fails for the wrong reason.
- `$LUTE test` already runs every test. `--verbose` prints each case. Snapshot tests are the separate `$LUTE test snapshots` command (`-u` accepts changes, `-i` reviews each one).
- Show every new test fails without the change: revert the fix, run the test, see it fail, restore the fix. Say in the PR that you did.
- After `$LUTE test snapshots -u`, read each new or changed `.snap` before keeping it. A snapshot records whatever the code printed, including a bug.
- Report results as they are. If a check fails or you skipped one, say so.

## Rules

A new rule touches four places in the same change:

1. `lute/cli/commands/lint/rules/<rule>.luau`
2. `DEFAULT_RULES` in `lintCore.luau`, only if the rule should be on by default
3. Tests: `defaultRulesPaths` and `LINT_RULE_MESSAGES` in `tests/cli/lint.test.luau`, plus cases, or a snapshot
4. `docs/cli/lint/<rule>.md`

- Report nothing when the code has a shape you do not fully understand. Missing a real problem is better than warning about correct code.
- A default rule runs on all code with no config. It fires only on code that is wrong, or almost always unintended. A rule that also fires on idiomatic Luau (see `reassigned_parameter`, `no_any`) can still ship in `rules/` with docs, and stays out of `DEFAULT_RULES`. If you are not sure, leave it out and say why in the PR.
- Use the helpers in "Useful helpers" before writing one: `@std/syntax/utils`, `@std/syntax/query`, `@std/syntax/visitor`, `@std/syntax/utils/trivia`, `@std/syntax/printer`, `@std/stringext`, `@std/tableext`. If another rule already has the check as a private function, move it somewhere both can use. Anything you add under `lute/std` is public API: match that module's naming and document it.
- Do not add a rule option for something lute already does: `ignores`, `off`, `severity`, `suppressible`, suppression comments.
- A message is a full sentence that says what is wrong and what to do instead, with code in backticks. Do not repeat the rule name. Use `warning` for likely bugs and `info` for style.
- An autofix is a drop-in or it does not exist: same behaviour, still parses, smallest span, never deletes a comment, no overlapping spans. `lintTestHelper`'s `expectedAutofixContents` is the whole file after `--auto-fix`. Include several fixes on one line, and a fix that changes the length of the text.
- Check `tag` and `kind` before reading fields that only one tag has. Look through `group` and `cast` nodes. Do not judge an argument count you cannot see (a trailing `...`, or a call as the last argument). A nested function runs later, not as part of the statement around it. Handle each write form that matters (`a = 1`, `a += 1`, `function a.b() end`, `local function a() end`) and skip the rest.
- Engine changes keep the guarantees in "Changing the engine": one bad file does not stop the run, exit codes stay `2` / `1` / `0`, suppression prints nothing, and parallel output matches `--sequential`.

## Comments

- Do not leave generated commentary: no narration of what the code does, no comments explaining a bug the change fixed, no notes addressed to the reviewer. A comment says why, in one or two lines, and only when the code cannot.
- Do not promise behaviour in a comment that the code does not guarantee.
- Before opening a PR, reread the diff and delete stray lines, debugging leftovers and comments you added along the way.

## Types

- Never add `:: any`, or any cast, to make `lute check` pass. Restructure the code. If the type checker is wrong, leave the error visible with a `-- LUAUFIX:` comment explaining it.

## Scope

- Do only what was asked. No drive-by refactors, renames or reformatting in a behaviour change, and no fields, types, options or helpers for a later PR.
- A gap you notice but did not cause goes in the PR description as a follow-up, not in the diff.

## Pull requests

- The title is a changelog sentence from the user's point of view (see `CONTRIBUTING.md`), not a summary of the diff.
- The description says what changed for users, how it was tested, and what was left out on purpose. Keep it short.
