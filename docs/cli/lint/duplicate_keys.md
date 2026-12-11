# duplicate_keys

This lint rule checks for uses of duplicate keys in table literals.
This includes map-like entries that may collide with array-like entries.

## Why this is discouraged

This pattern is most likely the result of a mistake, and the final table value will only use one of the values assigned to a duplicate key.

## Turning it off

`duplicate_keys` reports at `warning` severity. To change the severity, set `severity` in its `ruleconfigs` entry. To turn the rule off, set `off = true`:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				duplicate_keys = { off = true },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(duplicate_keys)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`duplicate_keys` will warn on the following:

```luau
local t = {
    key = 1,
    ["key"] = 2,
    "array-like-value1",
    "array-like-value2",
    [2] = "map-like-value"
}
```
