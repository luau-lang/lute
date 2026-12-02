local fs = require("@std/fs")
local path = require("@std/path")

-- An extensionless export target may resolve to `<target>.luau`,
-- `<target>.lua`, `<target>/init.luau`, or `<target>/init.lua`; exactly one
-- candidate must exist. These rules apply to source packages andpublished
-- artifacts.
local function validate(exports: { [string]: string }, hasFile: (string) -> boolean, moduleDescription: string)
	for publicName, target in exports do
		local matches = 0
		for _, candidate in { `{target}.luau`, `{target}.lua`, `{target}/init.luau`, `{target}/init.lua` } do
			if hasFile(candidate) then
				matches += 1
			end
		end
		assert(matches == 1, `Export '{publicName}' must resolve to exactly one {moduleDescription}: {target}`)
	end
end

local function validateFileNames(
	exports: { [string]: string },
	fileNames: { [string]: boolean },
	moduleDescription: string?
)
	validate(exports, function(candidate)
		return fileNames[candidate] == true
	end, moduleDescription or "module")
end

-- The package manifest (pkg.luau at the content root configures the package; 
-- it is never an importable module.
local function validateDirectory(exports: { [string]: string }, directory: string, manifestPath: string?)
	local resolvedManifestPath = if manifestPath then path.format(path.resolve(manifestPath)) else nil
	validate(exports, function(candidate)
		local candidatePath = path.join(directory, candidate)
		if resolvedManifestPath ~= nil and path.format(path.resolve(candidatePath)) == resolvedManifestPath then
			return false
		end
		return fs.exists(candidatePath) and fs.type(candidatePath) == "file"
	end, "module")
end

return table.freeze({
	validateFileNames = validateFileNames,
	validateDirectory = validateDirectory,
})
