---
title: empty_loop
---
# empty_loop

This lint rule checks for empty `while`, `repeat`, numeric `for`, and generic `for` loop bodies.

## Why this is discouraged

An empty loop is usually a body that was never written, or that was commented out without the loop itself. A `while` or `repeat` with an empty body also spins forever when its condition stays true.

## Options

This rule accepts the following configuration options:

- `comments_count` (boolean, default: `false`): When set to `true`, blocks that contain only comments are not considered empty and will not trigger a warning.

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
