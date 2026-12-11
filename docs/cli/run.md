# run

Run a Luau script. Can be omitted if you just pass the name of the script
to Lute. `lute run` also comes with a sampling profiler, that outputs json traces that can be
viewed at ui.perfetto.dev. The profiler currently only works with single threaded code.

## Usage

```bash
lute run <script.luau> [args...]
```
is equivalent to:

```bash
lute <script.luau> [args...]
```

```bash
lute --profile [--profile-output somefile] [--frequency <Hz> ] <script.luau> [args...]
```

will profile the execution of `script.luau` at the provided frequency, outputting the trace to a file called
somefile.


## Options

### `--fflags=<flags>`

Override Luau flags with a comma-separated list. `Name` or `Name=true` enables a flag, `Name=false` disables it,
`Name=<integer>` sets an integer flag, and a bare `true` or `false` sets every `Luau` flag. Lute prints a warning
for each unrecognized flag or value.

```bash
lute run --fflags=LuauSomeFlag=false script.luau
```

### `-h, --help`

Display this usage message.

### `--profile`

Enable profiling for the script being passed to `lute run`. Default sampling frequency is
10000Hz, and default output filename is `<datetime>_<filename>.json`.

### `--profile-output <filename>`

Sets the desired filename for the profile trace dump;

### `--frequency <number in Hz>`

Sets the frequency at which the profiler will sample the callstack.


