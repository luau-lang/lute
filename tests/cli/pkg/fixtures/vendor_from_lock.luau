local lockfile = require("@commands/pkg/loom-core/src/lockfile")
local path = require("@std/path")
local process = require("@std/process")
local vendor = require("@commands/pkg/loom-core/src/vendor")

local project = path.format(process.cwd())
local lock = lockfile.parseFile(path.format(path.join(project, "pkg.lock.luau")))
vendor.vendor(project, lock, true)
