# ifs_same_cond

This lint rule checks for an `elseif` whose condition is the same as the condition of an earlier branch of the same `if` statement or `if` expression. `if local x = a` is included: the condition is `a`, so `elseif local x = a` is reported.

It compares how the conditions are written, so differences in whitespace and comments do not matter. A condition that contains a function call is left alone, because the call can give a different result the second time.

## Why this is discouraged

An `elseif` only runs when every earlier condition was false. If its condition is the same as an earlier one, it is false again and the branch never runs. This is usually a copy and paste mistake, where one of the conditions was meant to be different.

## Turning it off

`ifs_same_cond` reports at `warning` severity. To change the severity, set `severity` in its `ruleconfigs` entry. To turn the rule off, set `off = true`:

```luau
return {
	lute = {
		lint = {
			ruleconfigs = {
				ifs_same_cond = { off = true },
			},
		},
	},
}
```

To leave one statement alone, put `-- lute-lint-ignore(ifs_same_cond)` on the line before it. [Suppression comments](./index.md#suppression-comments) has the other comments.

## Example violations

`ifs_same_cond` will warn on the following:

```luau
if state == "idle" then
	start()
elseif state == "idle" then
	resume()
end
```

You should instead do:

```luau
if state == "idle" then
	start()
elseif state == "paused" then
	resume()
end
```

The same applies to an `if` expression:

```luau
local label = if state == "idle" then "Start" elseif state == "idle" then "Resume" else "Wait"
```

This is not reported, because `next()` can return a different value each time it is called:

```luau
if next() then
	start()
elseif next() then
	resume()
end
```
