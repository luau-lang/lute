# almost_swapped

This lint rule checks for instances of attempted swaps (i.e. `a = b; b = a`).

## Why this is discouraged

This will never result in the expected behavior.
In the example above, the value of `b` will be assigned to `a`.
Then, this same value gets assigned back to `b` (a no-op), resulting in both identifiers being bound the original value of `b`.
You should instead use Luau's multiple assigment syntax, which will swap as expected (i.e. `a, b = b, a`).

## Turning it off

`almost_swapped` reports at `warning` severity. To change the severity, set `severity` in its `ruleconfigs` entry. To turn the rule off, set `off = true`:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				almost_swapped = { off = true },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(almost_swapped)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`almost_swapped` will warn on the following:

```luau
a = b
b = a
```

You should instead do:

```luau
a, b = b, a
```

## Autofix

`--auto-fix` rewrites the two statements as one swap, `a, b = b, a`. Check that a swap is what you meant, because the original code sets both names to the value of `b`.
