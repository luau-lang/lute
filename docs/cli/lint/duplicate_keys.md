# duplicate_keys

This lint rule checks for uses of duplicate keys in table literals.
This includes map-like entries that may collide with array-like entries.

Keys written as constants are checked, whether they are: a name (`key = 1`), a string (`["key"] = 1`), or a number (`[2] = 1`). 
`key` and `["key"]` are the same key, and so are `[1]` and `[1.0]`. 
Computed keys, like `[variableName] = 23`, are not compared.

If duplicates are found, a lint violation is reported on the last matching entry since its value is the one the table keeps.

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

In this table, `key = 1` and `["key"] = 2` both write the key `"key"`, and the two array-like entries occupy indices `1` and `2`, so `[2] = "map-like-value"` collides with `"array-like-value2"`.

You should instead give each entry its own key:

```luau
local t = {
    key = 1,
    otherKey = 2,
    "array-like-value1",
    "array-like-value2",
    [3] = "map-like-value"
}
```
