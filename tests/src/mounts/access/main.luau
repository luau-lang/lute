-- Covers allowedTargets on mounts. Batteries lists "paths", "collections/deck", "CLI" and
-- "missing/target". Open and Empty mount the same folder with no list and an empty list.

local luau = require("@std/luau")

local function requireFails(path: string, message: string)
	local ok, err = pcall(require, path)
	assert(not ok and string.find(tostring(err), message, 1, true), `{path}: {err}`)
end

local function probeFails(module: any, path: string, message: string)
	local ok, err = module.probe(path)
	assert(not ok and string.find(tostring(err), message, 1, true), `{path}: {err}`)
end

-- A blocked require reports exactly what a missing module reports.
local function sameAsMissing(blocked: string, missing: string)
	local _, blockedErr = pcall(require, blocked)
	local _, missingErr = pcall(require, missing)
	local expected = string.gsub(tostring(missingErr), missing, blocked, 1, true)
	expected = string.gsub(expected, `"{string.match(missing, "[^/]+$")}"`, `"{string.match(blocked, "[^/]+$")}"`)
	assert(tostring(blockedErr) == expected, `{blockedErr} ~= {expected}`)
end

-- The mount root is always public, and listed targets are reachable.
assert(require("@Batteries").name == "batteries")
assert(require("@Batteries/paths") == "paths")
assert(require("@Batteries/collections/deck").name == "deck")
assert(require("@Deck").name == "deck")

-- Targets match ignoring case.
assert(require("@Batteries/cli") == "cli")

-- A path may step through listed paths and their ancestors.
assert(require("@Batteries/paths/../collections/deck").name == "deck")

-- Stepping onto an unlisted path fails at that step, even if a later step would leave it.
sameAsMissing("@Batteries/math", "@Batteries/nowhere")
requireFails("@Batteries/paths/../math/../collections/deck", 'could not resolve child component "math"')
requireFails("@Math", "@math is not a valid alias")
requireFails("@Nowhere", "@nowhere is not a valid alias")

-- A listed path exposes nothing below it.
sameAsMissing("@Batteries/collections/deck/internal", "@Batteries/collections/deck/nothing")

-- A passable path that isn't listed looks like a folder with no init file.
requireFails("@Batteries/collections", "no module present at resolved path")
local collections = luau.resolveModule("@Batteries/collections", debug.info(1, "s"))
assert(string.match(collections, "store/batteries/collections$"), collections)

-- Listed targets that don't exist fail as missing modules.
requireFails("@Batteries/missing/target", 'could not resolve child component "missing"')

-- A mount without a list is open, and an empty list leaves only the root.
assert(require("@Open/math") == "math")
assert(require("@Empty").name == "batteries")
requireFails("@Empty/paths", 'could not resolve child component "paths"')

-- Code inside a mount's hierarchy reaches anything in it.
local batteries = require("@Batteries")
assert(select(2, batteries.probe("@self/math")) == "math")
assert(select(2, batteries.probe("@self/collections")) == "collections")
assert(select(2, require("@Deck").probe("@self/internal")) == "internal")

-- A mount instance that shares a source is outside the other's hierarchy.
probeFails(require("@Open"), "@Batteries/math", 'could not resolve child component "math"')
assert(select(2, require("@Open").probe("@Batteries/paths")) == "paths")

-- A require starts from the requiring script, so a mount alias back into its own instance is inside.
local consumer = require("@Consumer")
assert(select(2, consumer.probe("@Private")) == "private")
probeFails(consumer, "@Batteries/math", 'could not resolve child component "math"')
requireFails("@Consumer/private", 'could not resolve child component "private"')

-- A single-file mount ignores its list.
assert(require("@Json") == "json")
