local internalTypes = require("./internaltypes")
local pathLib = require("@std/path")

local ROOT_PREFIX = "config.lute.lint."

local function assertTableStructure(tbl: { [unknown]: unknown }, keytype: string, valuetype: string?, err: string)
	for k, v in tbl do
		assert(typeof(k) == keytype, err)
		if valuetype then
			assert(typeof(v) == valuetype, err)
		end
	end
end

local function assertIsArray(tbl: { [unknown]: unknown }, valuetype: string, err: string)
	return assertTableStructure(tbl, "number", valuetype, err)
end

-- `prefix` names the config in error messages, e.g. "config.lute.lint." or "team/recommended: "
local function assertValidConfig(candidate: any, prefix: string?)
	local p = prefix or ROOT_PREFIX

	if candidate.ignores then
		assert(typeof(candidate.ignores) == "table", `{p}ignores must be an array of filepath globs`)
		assertIsArray(candidate.ignores, "string", `{p}ignores must be an array of filepath globs`)
	end

	if candidate.globals then
		assert(typeof(candidate.globals) == "table", `{p}globals must be a table with string keys`)
		assertTableStructure(candidate.globals, "string", nil, `{p}globals must be a table with string keys`)
	end

	if candidate.rulepaths then
		assert(typeof(candidate.rulepaths) == "table", `{p}rulepaths must be an array of filepath globs`)
		assertIsArray(candidate.rulepaths, "string", `{p}rulepaths must be an array of filepath globs`)
	end

	if candidate.ruleconfigs then
		assert(typeof(candidate.ruleconfigs) == "table", `{p}ruleconfigs must be a table with string keys`)
		assertTableStructure(candidate.ruleconfigs, "string", nil, `{p}ruleconfigs must be a table with string keys`)
	end

	if candidate.paths then
		assert(typeof(candidate.paths) == "table", `{p}paths must be an array of filepath globs`)
		assertIsArray(candidate.paths, "string", `{p}paths must be an array of filepath globs`)
	end
end

local function isSharedConfigFile(configPath: pathLib.Pathlike): boolean
	return pathLib.basename(configPath) == ".config.luau"
end

-- `.config.luau` is shared with Luau and other tools, so its lint config lives
-- under `lute.lint`. Any other config file may return the lint config directly.
local function extractConfig(candidate: any, configPath: pathLib.Pathlike): internalTypes.LintConfig
	assert(typeof(candidate) == "table", `Lint config '{pathLib.format(configPath)}' must return a table`)

	local luteLintConfig
	if candidate.lute ~= nil then
		luteLintConfig = candidate.lute.lint
	elseif not isSharedConfigFile(configPath) then
		luteLintConfig = candidate
	end

	if luteLintConfig == nil then
		return {}
	end

	assertValidConfig(luteLintConfig)

	return luteLintConfig :: internalTypes.LintConfig
end

return {
	assertValidConfig = assertValidConfig,
	extractConfig = extractConfig,
}
