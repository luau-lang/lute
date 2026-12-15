# constant_table_comparison

This lint rule checks for instances of attempting to compare to table literals.

## Why this is discouraged

This will never result in the expected behavior.
In Luau, tables are stored and compared by *reference*, rather than by value.
This means that when you compare two variables containing tables, Luau will compare whether the two variables point to the same table in memory, rather than recursively comparing their keys and values.
When you compare to a table literal (i.e. `if x == { a = 3 } then ... end`), Luau will create a new table with a single entry (`a = 3`) in memory and check whether `x` references that table.
Since the table is newly created (and there wasn't even the chance to reassign `x` to that table) this comparison will always evaluate to `false`.

## Turning it off

`constant_table_comparison` reports at `warning` severity. To change the severity, set `severity` in its `ruleconfigs` entry. To turn the rule off, set `off = true`:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				constant_table_comparison = { off = true },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(constant_table_comparison)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`constant_table_comparison` will warn on the following:

```luau
if x == {} then
    ...
elseif x ~= {} then
    ...
end
```

You should instead do:

```luau
if next(x) == nil then
    ...
elseif next(x) ~= nil then
    ...
end
```

## Autofix

When one side is an empty table literal, `--auto-fix` replaces the comparison with an emptiness check: `x == {}` becomes `next(x) == nil`, and `x ~= {}` becomes `next(x) ~= nil`. This only works if `x` is always a table, because `next` errors on anything else. A comparison with a non-empty literal, such as `x == { 1 }`, has no fix.
