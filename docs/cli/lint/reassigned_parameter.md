# reassigned_parameter

This lint rule checks for reassignment of function parameters.

## Why this is discouraged

A reassigned parameter may lead to hard-to-spot bugs where code downstream of the assignment does not expect the parameter to have changed.

## Severity

When it's on, `reassigned_parameter` reports at `warning` severity. To change the severity, set `severity` in its `ruleconfigs` entry:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				reassigned_parameter = { severity = "info" },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(reassigned_parameter)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`reassigned_parameter` will warn on the following:

```luau
local function _(x)
	x = 2
	x += 3
end
```