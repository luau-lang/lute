# lint

`lute lint` is a programmable linter for Luau code, shipped as part of Lute.
As a linter, it works to statically analyze the user's code to warn them about common pitfalls they may be falling into, or to nudge them away from discouraged coding practices.
It is _programmable_ meaning that you can write a new lint rule for your Luau code _in Luau_.
It's also built on top of the official Luau language stack, allowing it to leverage the same parser used by Luau and Roblox, unlike third-party linters that rely on separate, custom parser implementations.
The examples folder contains two instances of sample lint rules.
You can find the full suite of `lute lint`'s bundled rules documented as sub-pages of this page and their source code [here](https://github.com/luau-lang/lute/tree/primary/lute/cli/commands/lint/rules). Bundled rules that are off by default (`if_same_then_else`, `no_any`, `prefer_const`, `reassigned_parameter`) can be enabled by setting `off = false` in `ruleconfigs`.

## Usage

```bash
lute lint [options] [paths...]
```

## Options

### `-h, --help`

Show this help message

### `-v, --verbose`

Enable verbose output

### `-r, --rules [RULE]`

Path to a single lint rule or a folder containing lint rules. If a folder is provided, any subfolders containing init.luau files will be treated as modules exporting lint rules, while all other .luau files will be treated as individual lint rules. If unspecified, the default lint rules are used.

Rules passed with `--rules` take precedence over every rule in the lint config, including rules in overrides (see [Rule Name Collisions](#rule-name-collisions)).

### `-c, --config [CONFIG]`

Path to file containing lute lint configuration table. If unspecified, lute lint will look for a `.config.luau` file in the working directory from which it is invoked.

A `.config.luau` file nests its lint configuration under `lute.lint`, as below. A dedicated lint config file returns the lint configuration directly (see [Lint Config Files](#lint-config-files)).

Configuration expects the following structure:
```luau
type RuleName = string

type Config = {
    lute: {
        lint: {
            -- Identifies this config in error messages
            name: string?,
            -- Configs to build on, applied in order before this one: a config table
            -- (usually from require) or a require-style path that lute lint loads
            extends: { string | LintConfig }?,
            -- Lint rule implementations, e.g. require("./rules/noFoo")
            rules: { LintRule }?,
            -- Array of globs (.gitignore style) to EXEMPT from linting
            ignores: { string }?,
            -- Table of string:unknown pairs; globals are passed down to each rule
            globals: { [string]: unknown }?,
            -- Array of paths from which to load local lint rules (similar to -r CLI option)
            rulepaths: { [string] }?,
            -- Specify per-rule options and overrides
            ruleconfigs: {
                [RuleName]: {
                    -- Array of globs (.gitignore style) that are EXEMPT from this rule
                    ignores: { string }?,
                    -- Override a rule's default severity
                    severity: ("warning" | "error" | "info" | "hint")?,
                    -- Pass custom options through to a rule;
                    -- see specific rule's implementation / docs for expected options structure
                    options: { [string]: unknown }?,
                    -- Disable a rule, or set to false to enable a bundled rule that is off by default
                    off: boolean?,
                    -- Set to false to make suppression comments not apply to this rule
                    suppressible: boolean?,
                },
            }?,
            -- Apply lint configuration only to files matching one of the override's paths
            overrides: {
                {
                    -- Array of globs (.gitignore style) that select files for this override
                    paths: { string },
                    -- Overrides support the same fields as the top-level lint config
                    ignores: { string }?,
                    globals: { [string]: unknown }?,
                    rulepaths: { [string] }?,
                    ruleconfigs: {
                        [RuleName]: {
                            ignores: { string }?,
                            severity: ("warning" | "error" | "info" | "hint")?,
                            options: { [string]: unknown }?,
                            off: boolean?,
                        },
                    }?,
                    -- Nested overrides apply only to files that match the paths from all overrides in the chain
                    overrides: { ... }?,
                },
            }?,
        }?,
    }?,
}
```

#### Lint Config Files

Lint configuration can live in the project's `.config.luau` or in a dedicated lint config file, such as `lint.config.luau`. Both support every field above. We recommend a dedicated file, since it can use `require`. The two differ in these ways:

| | `.config.luau` | Dedicated file, e.g. `lint.config.luau` |
| --- | --- | --- |
| Shape | Lint configuration nested under `lute.lint` | Returns the lint configuration directly |
| Found by | lute lint, automatically, in the working directory | Passing it with `--config` |
| `require` | Not allowed | Allowed |
| `extends` entries | Paths | Config tables, usually from `require`, or paths |

Lute uses `.config.luau` files to resolve aliases so a `.config.luau` file that calls `require` will break `@alias` requires across the project.
Instead, lint configs in `.config.luau` files can list `extends` entries as paths, which lute lint resolves like `require` paths, including aliases.
If a dedicated file (e.g. `lint.config.luau`) returns a table with a `lute` key, the lint config is read from `lute.lint`, just like `.config.luau`.

Here's what the same configuration might look like in each kind of file:

```luau
-- lint.config.luau, run with `lute lint --config lint.config.luau`
return {
    extends = { require("@teamlints/recommended") },
    ruleconfigs = {
        rulesOfHooks = { severity = "warning" },
    },
}
```

```luau
-- .config.luau, found automatically
return {
    luau = { aliases = { teamlints = "./Packages/teamlints" } },
    lute = {
        lint = {
            extends = { "@teamlints/recommended" },
            ruleconfigs = {
                rulesOfHooks = { severity = "warning" },
            },
        },
    },
}
```

The dedicated file example still needs the project to have a `.config.luau` file which defines the `@teamlints` alias.

#### Composing Configs

The `extends` config field can be used to build on shared configs, so that a project only needs to specify which options it wants to override.
Each entry of `extends` is either a config table or a path, depending on the kind of config file being extended (see [Lint Config Files](#lint-config-files)):

```luau
-- lint.config.luau
return {
    extends = { require("@teamlints/recommended") },
    ruleconfigs = {
        pedanticRule = { off = false }, -- opt in to a rule the preset ships off
        rulesOfHooks = { severity = "warning" }, -- the preset's options for this rule are kept
    },
}
```

A shared config is a module that returns a lint config. It can ship its own rules as values with `rules`:

```luau
-- teamlints/recommended.luau
return {
    name = "team/recommended",
    extends = { require("./base") },
    rules = { require("./rules/rulesOfHooks"), require("./rules/pedanticRule") },
    ruleconfigs = {
        pedanticRule = { off = true },
    },
}
```

Each `extends` entry is applied in order, followed by the config's own fields, and later layers win. An entry's own `extends` are applied before the entry itself: if a config extends `presetA` and then `presetB`, and `presetA` extends `presetC`, they're applied in the order `presetC`, `presetA`, `presetB`, then the config itself.

- Rules from `rules` and `rulepaths` are added, and a rule replaces an earlier rule with the same name (see [Rule Name Collisions](#rule-name-collisions)).
- `ignores`, rule-specific `ignores` and `overrides` are appended. An override entry may itself use `extends`, and overrides from a preset it extends are scoped to it (see [Config Overrides](#config-overrides)).
- `ruleconfigs` are merged per rule, so setting `severity` or `off` keeps earlier `options`. A later `options` table replaces the earlier one.
- `globals` are deep-merged; arrays replace.
- `rulepaths` in a config loaded from a path resolve against that config's directory. Otherwise they resolve against the directory of the config passed to lute lint.

A config reached more than once, through `require` or the same resolved path, is applied once. If a config fails to load, extends itself, or contains unknown keys or invalid values, it will produce an error with the chain of configs it was produced from.

#### Config Overrides

Use `overrides` to apply lint configuration to specific paths in a repo. Each override has a required, non-empty `paths` array containing `.gitignore`-style globs. When a file matches any glob in an override's `paths`, that override is applied for that file.

Overrides are evaluated in order and are cumulative. If multiple overrides match a file, later overrides are merged on top of earlier ones.

An override can contain its own `overrides`, either explicitly, or implicitly via a preset it extends. A nested override applies only to files that match its own `paths` and the `paths` of every override enclosing it, and is merged after the enclosing override.

Prefer a flat list of overrides where you can. With nesting, working out which settings apply to a file means tracing through every enclosing level.

Merge behavior:

- Rules from `rules` and `rulepaths` are added, and a rule replaces the rule with the same name for the override's files (see [Rule Name Collisions](#rule-name-collisions)).
- `ignores` and rule-specific `ignores` are appended.
- `globals` are shallow-merged, with later values replacing earlier values for the same key.
- `ruleconfigs` are merged one level per rule. For example, an override can add `severity = "error"` to a rule while preserving that rule's existing `options`.

For example, this config relaxes `unused_variable` in legacy code, makes it an error in actively maintained code, and turns it off in tests. The tests override comes last, so it wins for test files under `src/core`:

```luau
return {
    lute = {
        lint = {
            ruleconfigs = {
                unused_variable = { severity = "warning" },
            },
            overrides = {
                {
                    paths = { "src/legacy/**" },
                    ruleconfigs = {
                        unused_variable = { severity = "info" },
                    },
                },
                {
                    paths = { "src/core/**" },
                    ruleconfigs = {
                        unused_variable = { severity = "error" },
                    },
                },
                {
                    paths = { "**/*.test.luau" },
                    ruleconfigs = {
                        unused_variable = { off = true },
                    },
                },
            },
        },
    },
}
```

#### Rule Name Collisions

Rule names key `ruleconfigs`, suppression comments and reported violations, so only one rule runs per name. When two different rules share a name, the rule from the later layer replaces the earlier one:

- A rule from `rules`, `rulepaths` or `--rules` replaces the bundled rule with the same name. Run with `--verbose` to see which bundled rules were replaced.
- Custom rules follow the order configs are composed in (see [Composing Configs](#composing-configs)). Within one config, rules from `rulepaths` come first, in the order listed, with the files in a folder in sorted path order, followed by rules from `rules`.
- A rule in an override replaces the rule with the same name for the files the override applies to.
- Rules passed with `--rules` come last, so they replace any rule with the same name in the config, including in overrides.

Whenever one custom rule replaces another, lute lint writes a warning to stderr naming both. The same rule reached more than once, through `require` or the same rule file, isn't a collision.

When one custom rule replaces another, the `ruleconfigs` that earlier layers set for that name are dropped, since they were written for the replaced rule. The replacing layer's `ruleconfigs`, and those of later layers, still apply. For example, if a preset sets `severity = "error"` for its `noFoo` and the project loads a different `noFoo` from its `rulepaths`, the project's `noFoo` runs with its own default severity unless the project configures it. So a rule passed with `--rules` that replaces a config's rule ignores the config's `ruleconfigs` for that name, overrides included.

A custom rule that replaces a bundled rule keeps the `ruleconfigs` set for its name.

### `-j, --json`

Output lint violations in JSON format matching the LSP diagnostic spec.

### `-s, --string-input`

Lint the provided string input instead of reading from files.

### `--sequential`

Lint files sequentially instead of in parallel.

### `--auto-fix`

Automatically apply fixes for lint violations that provide a suggested fix. Assumes that suggested fixes do not overlap. Does nothing when linting string input.

### `--no-default-lints`

Disables the default lint rules.

## Arguments

Path(s) to the Luau file(s) or folders containing Luau files to be linted. Only files with .luau or .lua extensions will be linted.

## Suppression comments

Comments in the linted code can suppress violations of a rule:

- `-- lute-lint-ignore(RULE)` suppresses violations of `RULE` in the statement that follows the comment.
- `-- lute-lint-report(RULE)` reports violations of `RULE` in the statement that follows the comment, even inside a suppressed scope.
- `-- lute-lint-global-ignore(RULE)` at the start of a file suppresses violations of `RULE` in the whole file.

To enforce a rule everywhere, set `suppressible = false` in its `ruleconfigs` entry. Suppression comments then do not apply to that rule:

```luau
return {
    lute = {
        lint = {
            ruleconfigs = {
                divide_by_zero = { suppressible = false },
            },
        },
    },
}
```

## Exit codes

- `0`: No lint violations were found. With `--json`, linting completed, and any violations are in the JSON output.
- `1`: A lint rule reported a violation. Not used with `--json`.
- `2`: Linting did not complete: a lint rule errored, a file could not be linted (for example, it does not parse), a lint rule could not be loaded, or the lint configuration could not be resolved. If the lint configuration couldn't be loaded, then nothing is linted. Otherwise, `lute lint` still tries to lint and reports violations for files where linting didn't error. This code takes precedence over `1`.

## Examples

```bash
lute lint -r examples/lints/almost_swapped.luau bad_swap.luau
```

```bash
lute lint -r examples/lints/ lintee.luau src_code/
```
