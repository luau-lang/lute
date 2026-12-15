# empty_loop

This lint rule checks for empty `while`, `repeat`, numeric `for`, and generic `for` loop bodies.

A `while` or `repeat` whose condition calls a function is not reported. The call can return a different value each time, so the empty body can be a wait. Numeric and generic `for` loops are still reported.

```luau
local start = os.clock()
while os.clock() - start < 0.2 do
end
```

## Why this is discouraged

An empty loop is usually a body that was never written, or that was commented out without the loop itself. Nothing in an empty body changes the condition, so a `while` loop whose condition is true, or a `repeat` loop whose condition is false, never ends.

## Options

This rule accepts the following configuration options:

- `comments_count` (boolean, default: `false`): When set to `true`, blocks that contain only comments are not considered empty and will not trigger a warning.

## Turning it off

`empty_loop` reports at `warning` severity. To change the severity, set `severity` in its `ruleconfigs` entry. To turn the rule off, set `off = true`:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				empty_loop = { off = true },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(empty_loop)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`empty_loop` will warn on the following:

```luau
while condition do
end

repeat
until condition

for i = 1, 10 do
end

for _, value in items do
end
```

## Configuration

To treat blocks with only comments as non-empty, configure the rule with `comments_count: true`:

```luau
-- This will not trigger a warning when comments_count is true
while condition do
	-- TODO: implement this later
end
```

### Sample `.config.luau` file
```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				empty_loop = {
					options = {
						comments_count = true,
					},
				},
			}
		}
	},
}
```
