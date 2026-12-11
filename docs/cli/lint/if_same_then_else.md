# if_same_then_else

This lint rule checks for a branch of an `if` that has the same body as an earlier branch of the same `if`. It is off by default, because repeated bodies are often deliberate. Separate branches can read better than one combined condition, even though they do the same thing.

It compares how the bodies are written. Whitespace does not matter, and comments do not matter unless `comments_count` is set. The `else` branch counts as well. It checks `if` statements. An `if` expression is not checked.

An empty branch is left alone, because `empty_if_block` already reports it. A branch introduced by `if local x = ...` or `elseif local x = ...` is left alone too. The name can refer to a different value in each body, so the same statements are not the same code. `ifs_same_cond` still checks those conditions, so `if local x = a then ... elseif local x = a then` is reported there.

## Options

This rule accepts the following configuration options:

- `comments_count` (boolean, default: `false`): When set to `true`, comments are part of the body. Two branches that differ only by comments are not reported. Whitespace still does not matter.

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				if_same_then_else = {
					options = {
						comments_count = true,
					},
				},
			},
		},
	},
}
```

## Why this is discouraged

Two branches with the same body are usually a copy and paste mistake, where one of the bodies was meant to change. When the repetition is intended, combining the conditions with `or` states it once.

## Severity

When it's on, `if_same_then_else` reports at `warning` severity. To change the severity, set `severity` in its `ruleconfigs` entry:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				if_same_then_else = { severity = "info" },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(if_same_then_else)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`if_same_then_else` will warn on the following:

```luau
if kind == "circle" then
	return drawRound(shape)
elseif kind == "square" then
	return drawRound(shape)
else
	return drawFlat(shape)
end
```

You should instead do:

```luau
if kind == "circle" or kind == "square" then
	return drawRound(shape)
else
	return drawFlat(shape)
end
```

## Enabling the rule

Pass the rule file with `-r`, or add its path to `rulepaths`:

```luau
return {
	lute = {
		lint = {
			rulepaths = { "path/to/if_same_then_else.luau" },
		},
	},
}
```
