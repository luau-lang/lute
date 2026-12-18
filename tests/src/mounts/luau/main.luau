-- .mounts.luau behaves the same as .mounts.json.
assert(require("@Lib") == "lib")
assert(require("@Lib/public") == "public")
assert(not pcall(require, "@Lib/hidden"))

-- An empty table works as an empty allowedTargets list.
assert(require("@Closed") == "lib")
assert(not pcall(require, "@Closed/public"))

-- Mount aliases work too.
assert(require("@Other") == "other with lib")
