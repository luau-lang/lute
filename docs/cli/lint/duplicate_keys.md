# duplicate_keys

This lint rule checks for uses of duplicate keys in table literals.
This includes map-like entries that may collide with array-like entries.

Keys are compared when they are written as constants: a name (`key = 1`), a string (`["key"] = 1`) or a number (`[2] = 1`). `key` and `["key"]` are the same key, and so are `[1]` and `[1.0]`. A computed key such as `[k]` is not compared. The later entry is reported, because its value is the one the table keeps. Each nested table literal is checked on its own.

## Why this is discouraged

This pattern is most likely the result of a mistake, and the final table value will only use one of the values assigned to a duplicate key.

## Example violations

`duplicate_keys` will warn on the following:

```luau
local t = {
    key = 1,
    ["key"] = 2,
    "array-like-value1",
    "array-like-value2",
    [2] = "map-like-value"
}
```
