# suspicious_reverse_loop

This lint rule checks for numeric `for` loops that start at a length (`#x`) and end at a number less than or equal to `1`, with no step.

Parentheses and type assertions around either expression are ignored. A start such as `#x - 1` is a subtraction, so it is not reported. A loop that already has a step is not reported.

## Why this is discouraged

The step defaults to `1`, so the loop counts up. When the start is a length and the end is `1` or less, the body runs at most once instead of walking the table backwards.

## Turning it off

`suspicious_reverse_loop` reports at `warning` severity. To change the severity, set `severity` in its `ruleconfigs` entry. To turn the rule off, set `off = true`:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				suspicious_reverse_loop = { off = true },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(suspicious_reverse_loop)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`suspicious_reverse_loop` will warn on the following:

```luau
for i = #items, 1 do
	print(items[i])
end
```

You should instead do:

```luau
for i = #items, 1, -1 do
	print(items[i])
end
```

If the loop really should run only when the table is non-empty, write that directly:

```luau
if #items > 0 then
	print(items[#items])
end
```
