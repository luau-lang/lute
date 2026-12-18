---
order: 9
---

# Mounts

A `.mounts.luau` file places folders into your project's module hierarchy as
isolated modules called *mounts*. Each mount has its own identity and its own
aliases, so two mounts can share the same source on disk and still load as
separate modules.

Package managers and other tools can write `.mounts.luau` to tell Lute where
code lives, and Lute doesn't depend on any one of them.

## Example

Two services depend on the same version of `MySQL`, but each needs a different
version of `OpenSSL`. Both `MySQL` mounts read from one folder:

```luau
return {
	mounts = {
		ServiceA = { source = "./store/ServiceA-1.0.0", aliases = { MySQL = "@mounts/MySQL-1/src" } },
		ServiceB = { source = "./store/ServiceB-2.0.0", aliases = { SQL = "@mounts/MySQL-2/src" } },
		["MySQL-1"] = { source = "./store/MySQL-8.0.0", aliases = { OpenSSL = "@mounts/OpenSSL-3/lib" } },
		["MySQL-2"] = { source = "./store/MySQL-8.0.0", aliases = { OpenSSL = "@mounts/OpenSSL-1/lib" } },
		["OpenSSL-3"] = { source = "./store/OpenSSL-3.1.0" },
		["OpenSSL-1"] = { source = "./store/OpenSSL-1.1.1" },
	},
	aliases = {
		ServiceA = "@mounts/ServiceA/src",
		ServiceB = "@mounts/ServiceB/src",
		Database = "@mounts/MySQL-1/src",
	},
}
```

| Required from | Require | Result |
|---|---|---|
| your code | `require("@ServiceA")` | `src` in `ServiceA` |
| your code | `require("@Database")` | `src` in `MySQL-1`, the same module `ServiceA` gets from `@MySQL` |
| `ServiceB` | `require("@SQL")` | `src` in `MySQL-2`, a separate module from `MySQL-1` |
| `MySQL-2` | `require("@OpenSSL/hash")` | `lib/hash` in `OpenSSL-1` |
| `src/foo.luau` in `MySQL-2` | `require("../assets/certs")` | `assets/certs` in `MySQL-2` |
| `MySQL-1` | `require("@ServiceA")` | an error, because top-level aliases aren't visible inside mounts |

## Finding `.mounts.luau`

Each module looks for `.mounts.luau` the same way it looks for `.config.luau`,
starting from the folder that contains it and walking up. Lute uses the first
`.mounts.luau` it finds. A `.mounts.luau` inside a mount is ignored.

A project usually has one `.mounts.luau` at its root. Modules in different
projects can still require each other, and each one uses the `.mounts.luau`
above it.

When a module looks up an alias, Lute ignores any `.config.luau` or `.luaurc`
above the folder that holds its `.mounts.luau`.

## Mounts

Each entry in `mounts` has a key and a `source`. The key names the mount inside
`.mounts.luau` only. The `source` is a path to a file, a folder, or a folder with
an `init.luau`. It can be absolute, start with `~`, or be relative to the folder
that holds `.mounts.luau`.

A mount is isolated:

- `../` works inside a mount, but stops at the mount's root.
- Walking into a folder that another mount reads from stays inside the current
  mount.
- Absolute and `~` require paths fail inside a mount.
- A mount's own `.config.luau` files apply up to the mount's root, and no
  further.

Walking into a mount's `source` folder with an ordinary path, such as
`require("./store/MySQL-8.0.0/src")`, loads it as a plain module. The only way
into a mount is through an alias.

## Aliases

Top-level `aliases` apply to modules under the folder that holds
`.mounts.luau`. A mount's `aliases` apply to modules inside that mount.

An alias value can be anything a `.config.luau` alias value can be:

- `@mounts/<key>/<path>` refers to a mount by its key.
- `@<name>` refers to another alias in the same list.
- `@std` and `@lute` refer to Lute's built-in libraries.
- Relative paths resolve against the folder that holds `.mounts.luau`. A mount
  can reach a plain folder this way only when its `.mounts.luau` alias grants
  it.

Alias names and mount keys ignore case. `.mounts.luau` can't define an alias
named `mounts`. When `.config.luau` and `.mounts.luau` define the same alias,
`.config.luau` wins.

## Stack traces

A module inside a mount shows up in stack traces as `(1) MySQL-1/src/init.luau`.
The number identifies the `.mounts.luau` that declared the mount, and is assigned
in the order Lute reads them during a run. `lute test` snapshots replace it with
`(<MOUNT>)`.

## Errors

`.mounts.luau` runs in the same sandboxed Luau environment as `.config.luau`, so
it can't call `require`, yield, or access the filesystem, and execution times
out if it runs too long. It must return a single table. A broken entry raises an
error when a require navigates into it. If the whole file fails to load, aliases
from it fail, but relative requires still work.

`lute run` doesn't report problems in `.mounts.luau` until a require reaches
them.

`lute check`, `lute compile` and `@std/luau.resolveModule` don't support mounts
yet.
