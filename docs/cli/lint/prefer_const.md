# prefer_const

This lint rule recommends `const` for `local` bindings that are never reassigned. It is off by default, because `local` is valid Luau.

[Const bindings](https://luau.org/syntax/#const-bindings) work like `local`, but the name cannot be assigned again after initialization. The rule counts any write to the name as a reassignment: a plain assignment, a compound assignment such as `+=`, or `function name()`, including writes inside nested functions and blocks. A type annotation is kept. A declaration with several names, such as `local a, b = 1, 2`, can become `const` only when none of its names are written, because the keyword applies to the whole declaration. `local function` can become `const function`. `if local` in a statement or expression can become `if const`.

A declaration with no initializer is left alone, because `const` has to be initialized. Numeric `for` and generic `for` variables are not `local` declarations. `const` is a contextual keyword, so a variable named `const` is still valid: `local const = 42` can become `const const = 42`.

## Why this is discouraged

A binding that is never reassigned can be `const`. The compiler then rejects a later assignment to that name, including `+=` and an assignment inside a nested function.

`const` makes the binding immutable, not the value. `const t = {}` still allows `t.count += 1`. Freezing the table's contents is a separate step, `table.freeze`, and this rule does not check for that.

## Example violations

`prefer_const` will warn on the following:

```luau
local items = {}
items[1] = "first"

local function read(index)
	return items[index]
end

if local count = #items then
	print(count)
end
```

You should instead do:

```luau
const items = {}
items[1] = "first"

const function read(index)
	return items[index]
end

if const count = #items then
	print(count)
end
```

The rule replaces the `local` keyword with `const`.

## Enabling the rule

Copy [`prefer_const.luau`](https://github.com/luau-lang/lute/blob/primary/lute/cli/commands/lint/rules/prefer_const.luau) into your project, then pass it with `-r` or add its path to `rulepaths`. The rule loads its types through the `@lint` alias, so your `.config.luau` also defines that alias:

```luau
return {
	luau = {
		aliases = {
			lint = "@std/commands/lint/types",
		},
	},
	lute = {
		lint = {
			rulepaths = { "lints/prefer_const.luau" },
		},
	},
}
```
