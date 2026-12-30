# check

Type check Luau files.

## Usage

```bash
lute check <file1.luau> [file2.luau...]
```

## Options

### `-j<N>`

Type check with `N` threads. Defaults to the number of hardware threads, up to 8.

### `-h, --help`

Display this usage message.

## Ignoring files

Set `lute.check.ignores` in `.config.luau` to an array of `.gitignore`-style globs:

```luau
return {
    lute = {
        check = {
            ignores = { "**/*.d.luau", "**/*.snap.luau" },
        },
    },
}
```

`lute check` starts from the current directory and uses the nearest `.config.luau` that sets `ignores`. Globs are relative to the directory of that config, and they also apply to files you name on the command line.

An ignored file is still type checked when a file that isn't ignored requires it.
