---
order: 9
---

# Mounts

A `.mounts.json` file places folders into your project's module hierarchy as
isolated modules called *mounts*. Each mount has its own identity and its own
aliases, so two mounts can share the same source on disk and still load as
separate modules.

Package managers and other tools can write `.mounts.json` to tell Lute where
code lives, and Lute doesn't depend on any one of them.

## Example

Two services depend on the same version of `MySQL`, but each needs a different
version of `OpenSSL`. Both `MySQL` mounts read from one folder:

```json
{
    "mounts": {
        "ServiceA": { "source": "./store/ServiceA-1.0.0", "aliases": { "MySQL": "@mounts/MySQL-1/src" } },
        "ServiceB": { "source": "./store/ServiceB-2.0.0", "aliases": { "SQL": "@mounts/MySQL-2/src" } },
        "MySQL-1": { "source": "./store/MySQL-8.0.0", "aliases": { "OpenSSL": "@mounts/OpenSSL-3/lib" } },
        "MySQL-2": { "source": "./store/MySQL-8.0.0", "aliases": { "OpenSSL": "@mounts/OpenSSL-1/lib" } },
        "OpenSSL-3": { "source": "./store/OpenSSL-3.1.0" },
        "OpenSSL-1": { "source": "./store/OpenSSL-1.1.1" }
    },
    "aliases": {
        "ServiceA": "@mounts/ServiceA/src",
        "ServiceB": "@mounts/ServiceB/src",
        "Database": "@mounts/MySQL-1/src"
    }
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

## Writing mounts in Luau

A `.mounts.luau` file can replace `.mounts.json`. It returns the same table,
with the same fields, so it can use comments and local helpers:

```luau
-- Both services read MySQL from the same folder.
local function mysql(openssl: string)
    return { source = "./store/MySQL-8.0.0", aliases = { OpenSSL = `@mounts/{openssl}/lib` } }
end

return {
    mounts = {
        ["MySQL-1"] = mysql("OpenSSL-3"),
        ["MySQL-2"] = mysql("OpenSSL-1"),
        ["OpenSSL-3"] = { source = "./store/OpenSSL-3.1.0" },
        ["OpenSSL-1"] = { source = "./store/OpenSSL-1.1.1" },
    },
    aliases = { Database = "@mounts/MySQL-1/src" },
}
```

The script runs in the same sandbox as `.config.luau`, so it can't require
modules, read files, or see anything about the machine. It always returns the
same table. Tools edit `.mounts.json` and never write `.mounts.luau`.

Everything else in this guide applies to both files. A folder that holds both
`.mounts.json` and `.mounts.luau` is an error.

## Finding `.mounts.json`

Each module looks for `.mounts.json` the same way it looks for `.config.luau`,
starting from the folder that contains it and walking up. Lute uses the first
`.mounts.json` or `.mounts.luau` it finds. If that folder holds both, Lute stops
there and treats the folder as broken. A mounts file inside a mount is ignored.

A project usually has one `.mounts.json` at its root. Modules in different
projects can still require each other, and each one uses the `.mounts.json`
above it.

When a module looks up an alias, Lute ignores any `.config.luau` or `.luaurc`
above the folder that holds its `.mounts.json`.

## Mounts

Each entry in `mounts` has a key and a `source`. The key names the mount inside
`.mounts.json` only. The `source` is a path to a file, a folder, or a folder with
an `init.luau`. It can be absolute, start with `~`, or be relative to the folder
that holds `.mounts.json`.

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
`.mounts.json`. A mount's `aliases` apply to modules inside that mount.

An alias value can be anything a `.config.luau` alias value can be:

- `@mounts/<key>/<path>` refers to a mount by its key.
- `@<name>` refers to another alias in the same list.
- `@std` and `@lute` refer to Lute's built-in libraries.
- Relative paths resolve against the folder that holds `.mounts.json`. A mount
  can reach a plain folder this way only when its `.mounts.json` alias grants
  it.

Alias names and mount keys ignore case. `.mounts.json` can't define an alias
named `mounts`. When `.config.luau` and `.mounts.json` define the same alias,
`.config.luau` wins.

## Allowed targets

A mount can list `allowedTargets` to limit what code outside it can require.
Each target is a require path from the mount's root, such as
`collections/deck`:

```json
{
    "mounts": {
        "Batteries": { "source": "./store/batteries", "allowedTargets": ["paths", "collections/deck"] }
    },
    "aliases": { "Batteries": "@mounts/Batteries" }
}
```

| Require | Result |
|---|---|
| `require("@Batteries")` | the mount's root, which is always allowed |
| `require("@Batteries/collections/deck")` | `collections/deck` |
| `require("@Batteries/paths/../collections/deck")` | `collections/deck`, because each step is on the way to a target |
| `require("@Batteries/collections")` | an error, because `collections` is on the way to a target but isn't one |
| `require("@Batteries/collections/deck/internal")` | an error, because a target exposes nothing below it |
| `require("@Batteries/math")` | an error, because `math` isn't on the way to any target |

A require is checked when it starts outside the mount's hierarchy, from your
code or from another mount. It fails at the first step that leaves the
targets, and fails the same way as a require of a module that doesn't exist.
Code inside the mount can require anything in it. Two mounts that share a
`source` are separate hierarchies, so each one checks its own list.

A mount without `allowedTargets` is open to everything. An empty list allows
only the root. Targets ignore case and can name modules that don't exist. A
target can't be empty, start or end with `/`, contain `.` or `..` segments, or
end with `.luau` or `.lua`. A single-file mount ignores its list.

## Stack traces

A module inside a mount shows up in stack traces as `(1) MySQL-1/src/init.luau`.
The number identifies the `.mounts.json` that declared the mount, and is assigned
in the order Lute reads them during a run.

## Errors

`.mounts.json` is strict JSON, so comments and trailing commas are errors. A
broken entry raises an error when a require navigates into it. A mount with an
invalid `allowedTargets` list is broken, so a mistake in the list never allows
more than intended. If the whole
file fails to parse, aliases from it fail, but relative requires still work.

`lute run` doesn't report problems in `.mounts.json` until a require reaches
them. Run `lute check` to see every problem in each `.mounts.json` it reads.

A `.mounts.luau` that fails to run is broken in the same way as a
`.mounts.json` that fails to parse. Its table has no source positions, so Lute
reports problems in it at the start of the file. `lute check` also type checks
the returned table, and reports type errors at their line.

`lute compile` doesn't support mounts yet, and fails when a require uses one.
