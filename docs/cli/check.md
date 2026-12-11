# check

Type check Luau files.

## Usage

```bash
lute check <file1.luau> [file2.luau...]
```

## Options

### `-j<N>`

Type check with `N` threads. Defaults to the number of hardware threads, up to 8.

### `--fflags=<flags>`

Comma-separated list of Luau flags to enable or disable, such as `--fflags=LuauFlag1=true,LuauFlag2=false`.

### `-h, --help`

Display this usage message.
