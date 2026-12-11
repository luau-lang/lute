# check

Type check Luau files.

## Usage

```bash
lute check [options] <file1.luau> [file2.luau...]
```

## Options

### `--fflags=<flags>`

Override Luau flags with a comma-separated list. `Name` or `Name=true` enables a flag, `Name=false` disables it,
`Name=<integer>` sets an integer flag, and a bare `true` or `false` sets every `Luau` flag. Lute prints a warning
for each unrecognized flag or value.

```bash
lute check --fflags=LuauSolverConstraintLimit=1000 main.luau
```

### `-j<N>`

Type check with `N` threads. Defaults to the number of hardware threads, up to 8.

### `-h, --help`

Display this usage message.
