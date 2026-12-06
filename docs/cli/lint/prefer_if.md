# prefer_if

This lint rule prefers an `if` expression over `and` / `or` used to choose a value. It is off by default, because `and` and `or` are valid Luau.

It warns on the outermost `and` or `or` of a chain. Parentheses and type assertions around the chain are ignored. `and` / `or` in the condition of an `if`, `elseif`, `while`, `repeat`, or `if` expression is left alone. Luau has no `and` / `or` statement: `ready and start()` does not parse.

## Why this is discouraged

`found and found.name or "none"` is the usual stand-in for `if found then found.name else "none"`. It is not that expression: when `found.name` is falsy, the `or` still picks `"none"`.

`player and player.Name` is `if player then player.Name else player`. `value or "none"` is `if value then value else "none"`. An `if` expression says which value is which.

There is no autofix. Replacing `a and b or c` with `if a then b else c` changes the result when `b` is falsy.

## Example violations

`prefer_if` will warn on the following:

```luau
local value = found and found.name or "none"
local name = player and player.Name
local fallback = value or "none"
```

You should instead do:

```luau
local value = if found then found.name else "none"
local name = if player then player.Name else player
local fallback = if value then value else "none"
```

## Enabling the rule

Pass the rule file with `-r`, or add its path to `rulepaths`:

```luau
return {
	lute = {
		lint = {
			rulepaths = { "path/to/prefer_if.luau" },
		},
	},
}
```
