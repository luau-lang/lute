assert(require("./sibling") == "sibling")
assert(not pcall(require, "@sibling"))
assert(not pcall(require, "@outer"))
