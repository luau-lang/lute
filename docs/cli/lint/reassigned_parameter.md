# reassigned_parameter

This lint rule checks for reassignment of function parameters.
It is off by default, because reassigning a parameter is common in Luau, for example to fill in a default with `x = x or 1`.

## Enabling the rule

Copy [`reassigned_parameter.luau`](https://github.com/luau-lang/lute/blob/primary/lute/cli/commands/lint/rules/reassigned_parameter.luau) into your project, then pass it with `-r` or add its path to `rulepaths`. The rule loads its types through the `@lint` alias, so your `.config.luau` also defines that alias:

```luau
return {
	luau = {
		aliases = {
			lint = "@std/commands/lint/types",
		},
	},
	lute = {
		lint = {
			rulepaths = { "lints/reassigned_parameter.luau" },
		},
	},
}
```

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