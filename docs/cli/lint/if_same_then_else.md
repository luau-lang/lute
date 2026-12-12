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

Copy [`if_same_then_else.luau`](https://github.com/luau-lang/lute/blob/primary/lute/cli/commands/lint/rules/if_same_then_else.luau) into your project, then pass it with `-r` or add its path to `rulepaths`. The rule loads its types through the `@lint` alias, so your `.config.luau` also defines that alias:

```luau
return {
	luau = {
		aliases = {
			lint = "@std/commands/lint/types",
		},
	},
	lute = {
		lint = {
			rulepaths = { "lints/if_same_then_else.luau" },
		},
	},
}
```
