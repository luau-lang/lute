---
order: 2
---

# CLI Reference

Lute provides a command-line interface for running, type checking, compiling, testing, and linting Luau code.

## Usage

```bash
lute <command> [options] [arguments...]
```

If no command is specified, `run` is used by default.

## Commands

| Command | Description |
| ------- | ----------- |
| [check](./check) | Type check Luau files. |
| [compile](./compile) | Compile a Luau script into a standalone executable. |
| [debug](./debug/index.md) | Serve the Debug Adapter Protocol to surface debugging features |
| [lint](./lint/index.md) | Lint the specified Luau file using the specified lint rule(s) or using the default rules. |
| [lsp](./lsp) | Run the Luau language server for editor diagnostics and navigation. |
| [pkg](./pkg) | Manage package dependencies. |
| [run](./run) | Run a Luau script. |
| [self](./self) | Manage a Lute installation stored in `~/.lute`. |
| [setup](./setup) | Generate type definition files for the language server. |
| [test](./test) | Run tests discovered in .test.luau and .spec.luau files. |
| [transform](./transform) | Run a specified code transformation on specified Luau files. |

## Global Options

| Option | Description |
| ------ | ----------- |
| `-h`, `--help` | Display help message for the command. |
| `--version` | Show the lute version. |
