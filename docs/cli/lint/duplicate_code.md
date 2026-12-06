# duplicate_code

This lint rule checks for a run of statements that repeats an earlier run in the same file. It is off by default.

A copy still counts when it uses different local names or different literal values, as long as each name and value is used in the same places. Globals, field names, keywords and operators must match exactly. Whitespace and comments do not matter. The rule reports the later copy and names the line where the earlier copy starts.

The rule only compares code within one file.

## Why this is discouraged

Copied code has to be changed in every place it appears, and a fix made to one copy is easily missed in the others. Moving the shared code into a function keeps it in one place.

## Options

This rule accepts the following configuration options:

- `min_tokens` (positive integer, default: `50`): The number of tokens a run of statements needs before its copies are reported. Lower it to report shorter copies.

## Example violations

With `min_tokens` set to `20`, `duplicate_code` will report the second function, because it only differs from the first in its local names and literal values:

```luau
local function doubledTotal(items)
	local total = 0
	for _, item in items do
		if item.enabled then
			total += item.price * 2
		end
	end
	return total
end

local function tripledTotal(things)
	local sum = 0
	for _, thing in things do
		if thing.enabled then
			sum += thing.price * 3
		end
	end
	return sum
end
```

You should instead do:

```luau
local function totalEnabled(items, multiplier)
	local total = 0
	for _, item in items do
		if item.enabled then
			total += item.price * multiplier
		end
	end
	return total
end
```

## Enabling the rule

Pass the rule file with `-r`, or add its path to `rulepaths`. Set `min_tokens` in its `ruleconfigs` entry:

```luau
return {
	lute = {
		lint = {
			rulepaths = { "path/to/duplicate_code.luau" },
			ruleconfigs = {
				duplicate_code = {
					options = {
						min_tokens = 20,
					},
				},
			},
		},
	},
}
```
