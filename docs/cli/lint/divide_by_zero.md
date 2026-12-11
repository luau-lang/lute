# divide_by_zero

This lint rule checks for instances of divison, floor division, or taking the remainder with respect to the literal value 0.

## Why this is discouraged

Division and floor division by 0 will generally give `inf` or `-inf` (unless the dividend is 0).
The direct use of `math.huge` or `-math.huge` instead is encouraged.
Taking remainder with respect to 0 (i.e. `3 % 0`) will give `NaN`.
We instead encourage the use of `math.nan`.

## Turning it off

`divide_by_zero` reports at `warning` severity. To change the severity, set `severity` in its `ruleconfigs` entry. To turn the rule off, set `off = true`:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				divide_by_zero = { off = true },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(divide_by_zero)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`divide_by_zero` will warn on the following:

```luau
local x = 3 / 0
local y = -4 // 0
local z = 24 % 0
```

You should instead do:

```luau
local x = math.huge
local y = -math.huge
local z = math.nan
```
