-- Each entry in .mounts.json is malformed in exactly one way. The comments
-- live here because the mounts file is JSON, which has no comments.

local function fails(alias: string)
	local ok, err = pcall(require, alias)
	assert(not ok and string.find(tostring(err), "is not a valid alias", 1, true), `{alias}: {err}`)
end

-- Malformed entries don't stop the valid ones from loading. "Bad/Key" is an
-- invalid mount key, so it is dropped without affecting "Good".
assert(require("@Good") == "good")

-- The "NoSource" mount has no "source" field.
fails("@NoSource")

-- Mount keys are case-insensitive, so "Duplicate" and "duplicate" collide.
-- Neither is used.
fails("@Duplicate")

-- Aliases in a mounts file cannot refer to "@self".
fails("@SelfReference")

-- "@mounts/Unknown" names a mount that does not exist.
fails("@Unknown")

-- Alias names are case-insensitive, so "Twice" and "twice" collide. Neither
-- is used.
fails("@Twice")
