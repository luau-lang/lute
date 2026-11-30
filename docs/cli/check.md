# check

Type check Luau files. `lute check` follows [mounts](../guide/mounts) the same way `lute run` does, and reports problems in each `.mounts.json` it reads. When given a folder, it skips files inside the folders that mounts read from.

## Usage

```bash
lute check <file1.luau> [file2.luau...]
```

## Options

### `-h, --help`

Display this usage message.
