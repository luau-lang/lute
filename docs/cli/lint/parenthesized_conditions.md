# parenthesized_conditions

This lint rule checks for instances where the conditions of syntactic structures like if statements, while loops, and repeat loops have parenthesized conditions.

## Why this is discouraged

Although there is no semantic difference, the parentheses are unidiomatic and may detract from readability.

## Turning it off

`parenthesized_conditions` reports at `info` severity. To change the severity, set `severity` in its `ruleconfigs` entry. To turn the rule off, set `off = true`:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				parenthesized_conditions = { off = true },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(parenthesized_conditions)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`parenthesized_conditions` reports the following:

```luau
if (x > 5) then
    ...
end
```

You should instead do:

```luau
if x > 5 then
    ...
end
```

## Autofix

`--auto-fix` removes the parentheses around the condition.
