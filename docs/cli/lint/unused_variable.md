# unused_variable

This lint rule checks for instances of unused locals.
Unlike Luau's built-in linter, this also flags instances of unused function parameters and loop variables.
To silence instances of deliberately unused variables, lint warnings can be silenced by prefixing the variable name with `_`.

## Why this is discouraged

Unused variables can result in less readable code in the best case, and worse performance in the worst case.

## Turning it off

`unused_variable` reports at `warning` severity. To change the severity, set `severity` in its `ruleconfigs` entry. To turn the rule off, set `off = true`:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				unused_variable = { off = true },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(unused_variable)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`unused_variable` will warn on the following:

```luau
local function _(x)
	return nil
end
```

You should instead consider:

```luau
local function _()
    return nil
end
```

Or simply silence the warning:
```luau
local function _(_x)
	return nil
end
```