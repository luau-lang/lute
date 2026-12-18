# pkg

Manage dependencies declared in `pkg.luau`.

## Usage

```bash
lute pkg install
lute pkg install --vendor
lute pkg publish [--dry-run | --list]
```

## Scoped exports

Packages may declare a public import name for each supported entry point. The export name is independent of the module's path below the package content root:

```luau
return {
	package = {
		name = "batteries",
		version = "1.0.0",
		exports = {
			base64 = "base64",
			difftext = "difftext",
			Deque = "collections/deque",
		},
	},
}
```

Consumers require the public name:

```luau
local base64 = require("@batteries/base64")
local difftext = require("@batteries/difftext")
local deque = require("@batteries/Deque")
```

Targets are normalized, extensionless module paths relative to `content_root`. They cannot be absolute, escape the content root, contain an `init` component, or contain `@` (alias syntax). When a consumer requires an export, its target resolves to a file module (`base64` → `base64.luau` or `base64.lua`) or a directory module (`difftext` → `difftext/init.luau` or `difftext/init.lua`); the import fails if neither, or both, exist.

Consumers may require only an exact exported name. In the example above, consumers must import `@batteries/Deque`; they cannot import the module by its physical path, `@batteries/collections/deque`. Relative imports and `@self` imports within the package still use physical paths. An omitted `exports` field and `exports = {}` both expose no package subpaths. A root `init.luau` remains independently importable as `require("@batteries")`.

`pkg publish`, including `--dry-run` and `--list`, verifies that every export resolves to exactly one file included in the archive. The generated manifest in the archive records the map. On install, Lute compares each lockfile map with the selected package manifest: a path package's local `pkg.luau`, a GitHub package's checkout `pkg.luau`, or a registry package's extracted artifact `pkg.luau`. A normal install reconciles a difference by rewriting only that lockfile map; `pkg install --locked` fails instead and never updates the lockfile. GitHub packages whose checkouts are missing are materialized before this comparison.

Published registry versions are expected to keep their export map unchanged; a path dependency can change locally, and a GitHub dependency is immutable only when its revision is an immutable commit rather than a movable tag. This comparison detects a lockfile map that differs from the local source or cached artifact. It is not a content-integrity guarantee: if both a cached artifact and its lockfile map are altered consistently, an external registry digest or signature is required to detect it.

## Vendoring

Run `lute pkg install --vendor` to copy resolved registry and GitHub packages
from Lute's shared local store into `.lpm/` in the project directory. Each
reachable package is placed in a directory named from its lockfile key, with
unsafe path characters percent-encoded. This makes project-local package files
available to tools such as filesync, Rojo, and content-map workflows.

Path dependencies, including workspace members, stay where the project mounted
them; they are not copied into `.lpm/`. Registry and GitHub dependencies that
are reachable through those path dependencies are still vendored. Use
`--exclude-dev` with `--vendor` to omit dev-only dependencies.

Registry store entries are copied whole because their package filtering happened
at publish time. GitHub packages apply their `content_root` and `files` rules,
matching `pkg publish`. Re-running the command synchronizes `.lpm`, pruning
packages and files no longer selected while leaving unchanged files untouched.

## Publishing

Run `lute pkg publish` from a package directory to publish that package. 

Publishing evaluates `pkg.luau`, then writes a generated, normalized `pkg.luau` into the ZIP. The generated manifest flattens the values into the evaluated values rather than the original `require` expressions, and its production path and GitHub dependencies are converted to registry dependencies when they declare a version constraint. For example:

```luau
dependencies = {
	shared = { name = "acme/shared", sourceKind = "path", source = "../shared", version = "^2.0.0" },
}
```

is published as:

```luau
dependencies = {
	shared = { sourceKind = "registry", source = "acme/shared", version = "^2.0.0" },
}
```

Production path and GitHub dependencies without a version constraint are unsupported and cause publishing to fail. Development dependencies are retained without conversion. Virtual packages, which have no package name or version, cannot be published. The original manifest on disk is not modified.

### Package files

The ZIP contains files gathered from `content_root`, or from the package directory when `content_root` is not set. The `files` field filters those files using gitignore-style glob patterns. Patterns are relative to the content root and are applied in order; the last matching pattern determines whether a path is included.

In addition to common glob patterns the following is the behavior of files:
- A normal pattern includes matching files; a pattern prefixed with `!` excludes them.
- If at least one normal pattern is present, files that do not match any pattern are excluded. If `files` contains only `!` patterns, unmatched files are included.
- Hidden files and directories are excluded unless a positive `files` pattern explicitly includes them. `.gitignore` does not affect the archive.
- The source `pkg.luau` is excluded; the ZIP contains only the generated manifest at `pkg.luau`.
- Symlinks in the package source are not supported.

Use `--dry-run` to validate the manifest and build the ZIP in memory without uploading it. This does not require a registry or credentials and does not write an archive to disk.

Use `--list` to print the sorted list of files that would be included in the ZIP, including its generated `pkg.luau`, without building or uploading the package.

Uploads use the `registry` in the package's manifest and send the ZIP to `<registry>/api/v1/publish`. When registry credentials are available, Lute sends them as an HTTP Bearer token. It resolves them first from a configured credential provider, then from the auth store managed by `lute pkg auth --domain <registry-host> --token <token>`; publishing can proceed without credentials when the registry permits anonymous uploads (see more in Package-registry authentication).

## Package-source authentication

Lute authenticates GitHub package downloads by checking these sources in order:

1. The `GITHUB_TOKEN` environment variable.
2. A credential provider configured in `.config.luau`.
3. The `github.com` entry in the plaintext auth store at `~/.loom/auth.luau` (managed via `lute pkg auth`).

If no token is found, Lute proceeds without authentication.

## Package-registry authentication

Registry credentials are scoped to the registry host. When a credential is available, Lute sends it on both package reads and publishes as an HTTP Bearer token. When none is configured, Lute omits the `Authorization` header, allowing registries that permit anonymous access to handle the request.

Save a credential for a registry with:

```bash
lute pkg auth --domain registry.example.com --token "$REGISTRY_TOKEN"
```

Lute resolves registry credentials by checking a configured credential provider and then the plaintext auth store at `~/.loom/auth.luau`, managed by `lute pkg auth`. This allows credentials for multiple registries to coexist.

## Configuring credential providers

Credential providers can supply tokens for either package sources or package registries.

Add a `credentials` table to your project's `.config.luau`. The `providers` field is an array of paths, each pointing to a credential provider module:

```luau
return {
	lute = {
		credentials = {
			providers = { "./credentials/github.luau" }
		}
	}
}
```

Lute walks up the directory tree from the working directory to find the nearest `.config.luau` containing this field. Each path is resolved relative to the config file's location.

Each listed `.luau` file is a credential provider module with full access to `@std` libraries. Prefer secure helpers (for example `gh`) over plaintext tokens.

```luau
-- credentials/github.luau
local process = require("@std/process")
local stringext = require("@std/stringext")

return {
	host = "github.com",
	resolve = function(request)
		local result = process.run({ "gh", "auth", "token" "--hostname", request.host })
		return if result.ok then stringext.trim(result.stdout) else nil
	end,
}
```

Provider `resolve` functions receive a request with `protocol`, `host`, and an optional repository `path`. Return a token string, or `nil` to fall through to the plaintext store / unauthenticated request. Provider errors propagate to the caller.
