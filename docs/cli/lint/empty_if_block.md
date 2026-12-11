# empty_if_block

This lint rule checks for empty blocks in `if`, `elseif`, and `else` statements.

## Why this is discouraged

Empty conditionals are indicative of incomplete or poorly written code and detract from readability.

## Options

This rule accepts the following configuration options:

- `comments_count` (boolean, default: `false`): When set to `true`, blocks that contain only comments are not considered empty and will not trigger a warning.

## Turning it off

`empty_if_block` reports at `warning` severity. To change the severity, set `severity` in its `ruleconfigs` entry. To turn the rule off, set `off = true`:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				empty_if_block = { off = true },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(empty_if_block)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`empty_if_block` will warn on the following:

```luau
if condition then
end

if condition then
    -- Empty then block
elseif otherCondition then
    doSomething()
end

if condition then
    doSomething()
else
    -- Empty else block
end
```

## Configuration

To treat blocks with only comments as non-empty, configure the rule with `comments_count: true`:

```luau
-- This will not trigger a warning when comments_count is true
if condition then
    -- TODO: implement this later
end
```

### Sample `.config.luau` file
```luau
return {
	lute = {
        lint = { 
            rules = {
                empty_if_block = {
                    options = {
                        comments_count = true,
                    },
                },
            } 
        }
    },
}
```
