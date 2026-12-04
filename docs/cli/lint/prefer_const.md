---
title: prefer_const
---
# prefer_const

This lint rule recommends `const` for `local` bindings that are never reassigned. It is off by default, because `local` is valid Luau.

It checks `local` declarations, `local function` declarations, and `if local` bindings in statements and expressions. A declaration with no initializer is left alone, because `const` has to be initialized. `const` applies to every name in one declaration, so `local a, b = 1, 2` is left alone when either name is assigned later. Numeric `for` and generic `for` variables are not `local` declarations.

## Why this is discouraged

A binding that is never reassigned can be `const`. The compiler then rejects a later assignment to that name.

`const` still allows mutating a table or calling a method on the value. It only forbids assigning a new value to the name.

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

Pass the rule file with `-r`, or add its path to `rulepaths`:

```luau
return {
	lute = {
		lint = {
			rulepaths = { "path/to/prefer_const.luau" },
		},
	},
}
```
