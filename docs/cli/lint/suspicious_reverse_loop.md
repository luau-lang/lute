# suspicious_reverse_loop

This lint rule checks for numeric `for` loops that start at a length (`#x`) and end at a number literal of `1` or less, such as `1`, `0` or `0.5`, with no step.

Parentheses and type assertions around either expression are ignored. A start such as `#x - 1` is a subtraction, so it is not reported. A loop that already has a step is not reported. An end written as a name, an expression or a negative number, such as `n`, `n - 1` or `-1`, is not reported either.

## Why this is discouraged

The step defaults to `1`, so the loop counts up. When the start is a length and the end is `1` or less, the body runs at most once instead of walking the table backwards.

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
