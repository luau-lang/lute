---
order: 7
---

# Developer Tooling

We've invested considerable effort in the developer tooling experience for users
writing Luau with Lute. This section summarizes some of the tools you may want
to consider using on a day to day basis.

## [Language Server](../../cli/lsp)

`lute lsp` provides diagnostics, go to definition, hover, completion, signature
help, document symbols, and local references and rename. Configure your editor's
LSP client to run `lute lsp` for Luau files. Lute's builtin libraries and project
require aliases work without a separate setup step.

## [Testing](../../cli/test)

`lute test` is a builtin utility for discovering and running tests. Tests are
written using the `@std/test` library in `.spec.luau` or `.test.luau` files, in
a `tests/` directory and `lute test` will handle discovering and running these
tests for you.



## [Linting](../../cli/lint/index.md)

`lute lint` is a programmable linter for Luau code, shipped as part of Lute. It is programmable - you can write custom rules for your repository in Luau. It ships with a number of builtin rules, which you can run on your current directory with `lute lint`. For more information, check out the [lint documentation](../../cli/lint/index.md)!

## [Debugging](../../cli/debug/index.md)

`lute debug serve` connects Luau code to development environments via the Debug Adapter Protocol, allowing for easy debugging. Features supported include breakpoints, stepping, expression evaluation, and more. Additionally, you can use the `@lute/debugger` library to write your own personal debugging scripts!gi For more information, check out the [debug documentation](../../cli/debug/index.md).
