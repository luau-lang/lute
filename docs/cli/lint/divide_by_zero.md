# divide_by_zero

This lint rule checks for division, floor division, or taking the remainder by a literal `0`, such as `3 / 0`, `1 // 0.0` or `24 % 0`.

Only a number literal on the right-hand side counts. `x / zero`, `x / (0)`, `x / -0` and `x /= 0` are not reported.

## Why this is discouraged

Division and floor division by 0 will generally give `inf` or `-inf` (unless the dividend is 0).
The direct use of `math.huge` or `-math.huge` instead is encouraged.
Taking remainder with respect to 0 (i.e. `3 % 0`) will give `NaN`.
We instead encourage the use of `math.nan`.

## Example violations

`divide_by_zero` will warn on the following:

```luau
local x = 3 / 0
local y = -4 // 0
local z = 24 % 0
```

You should instead do:

```luau
local x = math.huge
local y = -math.huge
local z = math.nan
```
