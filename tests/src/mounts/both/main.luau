-- A folder with both .mounts.json and .mounts.luau is an error. Its aliases fail, but relative requires still
-- work, the same as a .mounts.json that fails to parse.
assert(require("./sibling") == "sibling")
assert(not pcall(require, "@Sibling"))
