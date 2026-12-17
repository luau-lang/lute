# unused_variable

This lint rule checks for unused locals.
Unlike Luau's built-in linter, this also flags unused function parameters and loop variables.
A local counts as used when its value is read. Assigning to it doesn't count, including `x += 1`, and neither does a local function that only calls itself.
To mark a variable as deliberately unused, start its name with `_`.

## Options

`unused_variable` supports marking functions with write-only arguments in via lint config. 
Each option in its config should name a function arguments that it never reads and only writes to, and list those argument positions.
A local that is only passed in those positions is still reported as unused.
`table.insert`'s first argument is included by default. 
Currently, names in `unused_variable` configs can have at most two parts, such as `queue.push`.

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				unused_variable = {
					options = {
						["queue.push"] = { 1 },
					},
				},
			},
		},
	},
}
```

With this config, `t` is reported:

```luau
local t = {}
queue.push(t, 1)
```

## Why this is discouraged

Unused variables can result in less readable code in the best case, and worse performance in the worst case.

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