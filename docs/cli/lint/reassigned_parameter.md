# reassigned_parameter

This lint rule checks for reassignment of function parameters. It is off by default.

## Why this is discouraged

A reassigned parameter may lead to hard-to-spot bugs where code downstream of the assignment does not expect the parameter to have changed.

## Example violations

`reassigned_parameter` will warn on the following:

```luau
local function _(x)
	x = 2
	x += 3
end
```

You should instead store the new value in a local of its own:

```luau
local function _(x)
	local y = 2
	y += 3
	return x + y
end
```

## Enabling the rule

Set `off = false` for `reassigned_parameter` in `ruleconfigs`:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				reassigned_parameter = { off = false },
			},
		},
	},
}
```
