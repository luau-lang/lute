# lsp

Run Lute's Language Server Protocol server over standard input and output.

```bash
lute lsp
# Equivalent, for clients that pass an explicit transport flag:
lute lsp --stdio
```

Configure your editor's LSP client with the executable `lute`, arguments
`["lsp"]`, and the `luau` file type. Use your project directory as the workspace
root. `lute lsp --help` prints command help.

The server includes Luau's builtins and Lute's `@lute` and `@std` modules. It uses
the same require resolution, aliases, `.luaurc`, and `.config.luau` settings as
`lute check`. You do not need to run `lute setup` to use this server. Custom global
definitions come from `lute.check.definitions` in the workspace's configuration.

Supported editor features:

- Type, syntax, and Luau lint diagnostics, updated when documents open, change,
  save, or close.
- Go to definition for local bindings, functions, table properties, type aliases,
  imported types, and require paths, including unsaved modules.
- Hover types and completion for locals, globals, types, and table members.
- Signature help and document symbols.
- References, highlights, and rename for local bindings. Rename rejects invalid
  identifiers and names that would conflict with existing bindings.

Edits are incremental and use the LSP's UTF-16 positions. Open documents take
precedence over disk contents; editing a dependency also refreshes diagnostics
for its open dependents. Stale document versions are ignored. Embedded library
definitions are written to a content-addressed cache under the system temporary
directory, allowing ordinary LSP clients to open them with file URIs.

The server registers file watchers when the client supports dynamic registration.
Clients can also send `workspace/didChangeWatchedFiles` and
`workspace/didChangeConfiguration` to refresh disk files and configuration.
Custom global definition files are reloaded from disk when saved or reported as
changed by a file watcher.

References and rename currently operate on local bindings within a document;
the server does not build a workspace-wide reference index. Rename does not
change exported bindings or an implicit method `self` parameter. Custom global
definitions use the first workspace root when multiple folders are supplied.

## Reusing the typechecker

The server's analysis API is available to Luau programs through `@lute/luau` and
`@std/luau`. Each checker retains its module graph between requests. Results are
independent snapshots, so they remain valid after further edits.

```luau
local luau = require("@lute/luau")
local checker = luau.typechecker()

checker:setsource("main.luau", "local value: number = 'hello'\nreturn value\n")
for _, diagnostic in checker:check("main.luau") do
    print(diagnostic.code, diagnostic.message)
end

local hover = checker:hover("main.luau", { line = 1, column = 8 })
if hover then
    print(hover.type)
end

-- Remove the override and read from disk again.
checker:setsource("main.luau", nil)
```

Analysis positions use **zero-based lines and UTF-8 byte columns**. Ranges are
half-open. This differs from LSP's UTF-16 character offsets; the server's document
module performs that conversion. `check` returns the requested module's
diagnostics and configuration errors, after checking its dependencies.

Additional methods include `source`, `invalidate`, `definition`, `complete`,
`references`, `localbinding`, `rename`, `signatures`, and `symbols`. Pass
`{ rootpath = projectDirectory }` to select the search root for custom global
definitions, or `{ configpath = configFile }` to select their configuration
explicitly. All filesystem paths may be absolute or relative to the current
directory. Embedded source identifiers include `@std/io.luau`, `@lute/io.luau`,
and `@luau` for Luau's builtin declarations.
