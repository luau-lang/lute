# Lute Lint

`lute lint` is a programmable linter for Luau code, shipped as part of Lute.
As a linter, it works to statically analyze the user's code to warn them about common pitfalls they may be falling into, or to nudge them away from discouraged coding practices.
It is _programmable_ meaning that you can write a new lint rule for your Luau code _in Luau_.
It's also built on top of the official Luau language stack, allowing it to leverage the same parser used by Luau and Roblox, unlike third-party linters that rely on separate, custom parser implementations.

## Usage

`lute lint` can be invoked by calling `lute lint <LUAU FILE>` or `lute lint <FOLDER WITH LUAU FILES>` (use `lute lint --help` for more uses).
`lute lint` comes with a set of default lint rules which will run automatically when it is called.
This collection of builtin default lint rules is under active development.
We're also working on [Mandolin](https://github.com/luau-lang/mandolin), a VSCode extension to surface lint violations in the editor, rather than just on the command line.

## ✨ Contributing to `lute lint`

This section is for people changing `lute lint` itself: adding a bundled rule, fixing one, or changing the engine that runs them. If you want to write rules for your own project, see the [`lute lint` docs](https://lute.luau.org/cli/lint/) instead.

Read the repo's [`CONTRIBUTING.md`](../../../../CONTRIBUTING.md) first. It covers code style, PR titles and labels, and the expectation that every change comes with tests.

### 🗺️ Where things live

| Path | What it is |
|---|---|
| `lute/cli/commands/lint/rules/` | The bundled rules, one file each |
| `lute/cli/commands/lint/lintCore.luau` | Loads rules and config, applies suppression comments and autofixes. `DEFAULT_RULES` lists the rules that run without config |
| `lute/cli/commands/lint/init.luau` | Command-line arguments and `--help` |
| `lute/cli/commands/lint/lint.luau`, `worker.luau` | Running files in parallel |
| `lute/cli/commands/lint/printer.luau`, `lsp/` | Printed output and LSP-format (`--json`) output |
| `lute/cli/commands/lint/internaltypes.luau` | Types that rule authors don't see |
| `lute/std/libs/commands/lint/types.luau` | The public rule types (`LintRule`, `LintViolation`, `RuleContext`), loaded in rules as `@lint` |
| `lute/std/libs/commands/lint/util.luau` | Checks that several rules share (`unwrap`, `containsSyntax`, `containsCall`, `containsComment`, `isBlockEmpty`), loaded as `@std/commands/lint/util`. It lives in `std` so a rule file copied out of lute's source can load it too |
| `lute/std/libs/syntax/` | The parser, CST types, `visitor` and `query`, which rules are written against |
| `tests/cli/lint.test.luau` | Integration tests that run the built `lute lint` |
| `tests/cli/lint/snapshots/`, `tests/cli/lint/default/snapshots/` | Snapshot (golden) tests |
| `docs/cli/lint/index.md` | User docs for options, config, suppression comments and exit codes |
| `docs/cli/lint/<rule>.md` | One page per rule |

### ♻️ Useful helpers

Here are some `@std` libraries and helpers which are used frequently by `lute lint`.

| To... | Use |
|---|---|
| Check a node's type and narrow it (`isExprCall`, `isStatLocal`, `isRequireCall`, ...) | `@std/syntax/utils` |
| Find every node of a kind, then filter or map the results | `@std/syntax/query` (`findAllFromRoot`, `filter`, `mapToArray`) |
| Walk the tree and handle only the node kinds you care about | `@std/syntax/visitor` |
| Read the comments and whitespace around a node | `@std/syntax/utils/trivia` (`leftmostTrivia`, `rightmostTrivia`) |
| Turn a node back into source text | `@std/syntax/printer` |
| Peel parentheses, compare nodes, or check for calls, comments and empty blocks | `@std/commands/lint/util` |
| Work with strings and tables | `@std/stringext`, `@std/tableext` |
| Exclude files, turn a rule off, change its severity | Lute's own settings (see Options below), not a rule option |

If a helper isn't there and it isn't specific to one rule, add it to the shared library and give it tests. If another rule already has the check as a private function, move it somewhere both can use instead of copying it. Anything under `lute/std` is public API: match the naming of the module you add it to, and document it.

### 🧩 Adding a rule

It's better for a rule to miss a real problem than to warn about correct code. A wrong warning teaches people to ignore the rule. When the code has a shape the rule doesn't fully understand, report nothing.

Adding a new rule needs to touch four different places in the codebase:

1. **The rule:** `lute/cli/commands/lint/rules/<rule>.luau`.
2. **The default list:** add the name to `DEFAULT_RULES` in `lintCore.luau`, but only if the rule should be on by default (see below).
3. **Tests:** in `tests/cli/lint.test.luau`, add the rule to `defaultRulesPaths` and its message to `LINT_RULE_MESSAGES`, then add its cases, or add snapshot cases.
4. **Docs:** `docs/cli/lint/<rule>.md`. Start with a `# <rule>` heading and do not set a frontmatter `title`. Describe what it checks, add a "Why this is discouraged" section, document any options, and show example violations next to the code to write instead. `tests/cli/lint/rule_docs.test.luau` checks that every rule page has that heading and those two sections.

#### The shape of a rule

Start from a small rule such as `divide_by_zero.luau`. Every rule has this shape:

```luau
local lintTypes = require("@lint")
local path = require("@std/path")
local syntax = require("@std/syntax")

local name = "my_rule"
local message = "What is wrong. What to do instead."
local target = "https://lute.luau.org/cli/lint/my_rule.html"

local function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	local violations = {}
	-- find nodes with `@std/syntax/visitor` or `@std/syntax/query` and add violations
	return violations
end

local rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)
```

Each violation sets `lintname`, `location`, `message`, `severity`, `sourcepath` and `target`. It can also set a `suggestedfix` (see Autofixes below).

#### 🚦 On by default, or not?

A default rule runs on all code with no lute lint configs. It should only fire on code that is wrong, or almost always unintended.

A rule that also fires on idiomatic Luau, such as reassigning a parameter (`reassigned_parameter`) or using `any` (`no_any`), can still ship in `rules/` with its docs. It just stays out of `DEFAULT_RULES`, and users turn it on with `-r` or `rulepaths`.

If you're not sure, leave it out of `DEFAULT_RULES` and say why in the PR.

#### 💡 Tips and tricks

- **Tags.** Check a node's `tag` (and `kind`) before reading fields that only one tag has.
- **Parentheses and casts.** `(x)` and `x :: T` are still `x`, so look through `group` and `cast` nodes before matching a shape.
- **Hidden argument counts.** A trailing `...`, or a call as the last argument, can expand to any number of values. Don't judge an argument count you can't see.
- **Nested functions.** A function body runs later, not as part of the statement around it. Don't treat it as part of the enclosing control flow.
- **Writes.** A write can be `a = 1`, `a += 1` (both a read and a write), `function a.b() end` or `local function a() end`. Handle each form that matters to the rule, and deliberately skip the rest.
- **New syntax.** When Luau adds syntax (`if local`, `const`), check the visitor handles the new node kinds. A visitor that misses one also misses everything under it.

#### 💬 Messages and severity

A lint rule message should be a full sentence that says what's wrong and what to do instead, with code in backticks:

> This variable is unused. Prefix its name with '_' to indicate that it is intentionally unused.

Keep it short, and don't repeat the rule's name: the output already shows it. Match how sure the rule is: say "This variable is unused" when that's certain, and "This looks like a failed attempt to swap" when the rule is guessing at intent.

Use `warning` for likely bugs and `info` for style hints. Users can override severity in their config.

#### ⚙️ Options

Lute already gives every rule a set of settings: `ignores` (globs), `off`, `severity` and `suppressible` in `ruleconfigs`, plus suppression comments. Use those rather than adding a rule option for the same thing.

When a rule does need an option:
- read it from `context.options`
- check that it has the right shape
- document it on the rule's page

#### 🔧 Autofixes

A `suggestedfix` is `{ location, fix }`: the span to replace, and the text to put there. Fixes are welcome when the fix is obvious, but only if they are safe:

- **Drop-in only.** The fixed code must behave the same and still parse. If any case is uncertain, report the violation without a fix.
- **Keep the user's formatting.** Replace the smallest span that does the job, not a rebuilt version of the surrounding code.
- **Never delete a comment.** If the span you would replace contains one, report without a fix.
- **No overlaps.** `--auto-fix` applies every fix in a file in one pass, last to first, so fixes must not overlap.

`lintTestHelper` in `tests/cli/lint.test.luau` takes `expectedAutofixContents`: the whole file after `--auto-fix`. Setting it makes the helper pass `--auto-fix` and check the written file matches that string. Include a case with several fixes on one line, and one where a fix changes the length of the text. Those are where a bad span or the wrong apply order shows up.

### 🛠️ Changing the engine

Changes to the engine need to keep a few things:

- **One bad file never stops the run.** A file that doesn't parse, a rule that throws, or a rule that fails to load is reported, and everything else is still linted.
- **Exit codes mean one thing each.** `2` means linting didn't complete, `1` means a rule reported a violation, `0` means neither. `docs/cli/lint/index.md` has the full definition.
- **Suppression is silent.** A suppression comment prints nothing when it applies. `lute-lint-ignore` and `lute-lint-report` work per rule, and the innermost one wins.
- **Parallel and sequential output match.** Workers can't share functions across VMs, so each one rebuilds rules and config from their paths. The test helper checks that `--sequential` and parallel runs give the same output.

Lint runs on every file in a project, so code that runs for every file or every node needs to be fast:

- Move work that doesn't depend on the file out of the per-file loop, and work that doesn't depend on the node out of per-node callbacks.
- Look things up in a set or a scope stack rather than searching a list.
- Avoid copying violations, or wrapping arguments in tables, in code that runs per node.

When you add a field to a public type (`LintViolation`, `RuleContext`), add a comment that tells rule authors how to use it. Types rule authors don't need go in `internaltypes.luau`. Keep fields read-only where possible.

If the change affects command-line behaviour, update `--help` and `docs/cli/lint/index.md` in the same PR.

### 🧪 Tests

Build lute first, then run tests from the repo root with the lute you built:

```sh
LUTE=$(lute tools/luthier.luau build Lute.CLI --which)
$LUTE test --verbose                                   # all tests (`lute test` alone does the same)
$LUTE test snapshots                                   # snapshot tests (-u accepts changes, -i reviews each one)
```

The lint tests run the built executable, so rebuild after changing anything under `lute/std` or `lute/cli`.

A few things the tests need to cover:

- **A test that shows the change.** It should fail without your change and pass with it.
- **What the rule leaves alone, as well as what it reports.** Test the neighbours of the change too. A change to how statements are handled gets tests in functions, `do` blocks and nested scopes. A suppression change shows that unsuppressed code next to it still reports.
- **Expected output.** Every case asserts the expected output, not just an exit code.
- **Snapshots for printed output.** Add `tests/cli/lint/snapshots/<case>.snap.luau`, run `$LUTE test snapshots -u` to create `<case>.snap`, and read the result. Per-case arguments and exit codes go in `overrides` in `snap.config.luau`. Tests that parse `--json` output stay as Luau tests. Converting a test to a snapshot must not loosen what it checks.
- **Self-contained tests.** Use `lintTestHelper` and the constants at the top of `lint.test.luau`. Write into a fresh subdirectory of the temp directory, keep config files apart from the files being linted, and don't rely on the working directory or the order tests run in.
- **Line endings.** CI runs on Windows, so normalize them (`testutil.normalizeLineEndings`) before comparing output.
- **Fixture files.** CI runs `lute lint .` on the repo itself. Fixture files that are meant to break rules need an ignore glob in the repo's `.config.luau`; ignoring a whole folder is preferred.

### ✅ Before you open the PR

CI blocks merging on all of these, so run them locally:

```sh
$LUTE test --verbose
$LUTE test snapshots
$LUTE lint -v .
$LUTE format -c -v .
stylua --check . .lute
$LUTE check <changed .luau files>
```

A few other things:

- **No `:: any` or other casts that only silence the type checker.** Restructure the code instead (for example, write one function over `CstStatLocal | CstStatConst`). If the type checker is wrong, leave the error visible and explain it with a `-- LUAUFIX:` comment.
- **Tidy code.** Sort requires by local name, return early instead of nesting, give long conditions a name, and don't shadow variables.
- **No unused functions, parameters or types**, and nothing added "for a later PR".
- **Comments that say why, briefly.** Don't narrate the code, explain a bug that's already fixed, or promise behaviour that might change.
- **Small PRs.** Keep a refactor and a behaviour change in separate PRs. A gap you spot but didn't cause is a follow-up.
- **A changelog-ready title**, labelled per `CONTRIBUTING.md`: for example "Fixes lute lint crashing on violations inside table types", labelled `cli`. Add `bug` for a fix.

## Contact

Both `lute lint` and Mandolin are under active development. If you run into any problems or have any questions, feel free to reach out to skanosue@roblox.com or the rest of the Luau team!
