# parenthesized_conditions

This lint rule checks for conditions wrapped in parentheses in `if`, `elseif`, `while`, and `repeat ... until` statements, and in `if` expressions. Only a condition that is one parenthesized group is reported, so `if (a) and b then...` is not.

## Why this is discouraged

Although there is no semantic difference, the parentheses are unidiomatic and may detract from readability.

## Example violations

`parenthesized_conditions` will warn on the following:

```luau
if (x > 5) then
    print("big")
end
```

You should instead do:

```luau
if x > 5 then
    print("big")
end
```

## Autofix

`--auto-fix` removes the parentheses around the condition.
