local pathLib = require("@std/path")
local tableext = require("@std/tableext")

local CONFIG_KEYS: { [string]: boolean } = {
	name = true,
	extends = true,
	rules = true,
	ignores = true,
	globals = true,
	rulepaths = true,
	ruleconfigs = true,
	overrides = true,
	paths = true,
}

local function isTableOf(value: unknown, keytype: string, valuetype: string?): boolean
	if typeof(value) ~= "table" then
		return false
	end
	for k, v in value :: { [unknown]: unknown } do
		if typeof(k) ~= keytype or (valuetype ~= nil and typeof(v) ~= valuetype) then
			return false
		end
	end
	return true
end

local function isArray(value: unknown, valuetype: string?): boolean
	return isTableOf(value, "number", valuetype) and tableext.isArray(value :: { [unknown]: unknown })
end

-- Checks the shape of a lint config: the root config, a config it extends, or an override.
-- `trail` names the config and the configs it was reached through, e.g. { "my-game", "team/x" }.
local function assertValidConfig(candidate: unknown, trail: { string }, isOverride: boolean)
	local label = table.concat(trail, " > ")
	local function fail(message: string): never
		error(`{label}: {message}`, 0)
	end
	-- The root config's fields are named by where they live in .config.luau
	local fieldPrefix = if #trail == 1 then "config.lute.lint." else `{label}: `
	local function failField(field: string, message: string): never
		error(`{fieldPrefix}{field} {message}`, 0)
	end

	if typeof(candidate) ~= "table" then
		fail(`config must be a table (got {typeof(candidate)})`)
	end
	local config = candidate :: { [unknown]: unknown }

	for key in config do
		if typeof(key) ~= "string" or not CONFIG_KEYS[key] then
			fail(`unknown key '{key}'`)
		end
	end

	if config.name ~= nil and typeof(config.name) ~= "string" then
		failField("name", "must be a string")
	end
	if config.ignores ~= nil and not isArray(config.ignores, "string") then
		failField("ignores", "must be an array of filepath globs")
	end
	if config.globals ~= nil and not isTableOf(config.globals, "string") then
		failField("globals", "must be a table with string keys")
	end
	if config.rulepaths ~= nil and not isArray(config.rulepaths, "string") then
		failField("rulepaths", "must be an array of filepath globs")
	end
	if config.ruleconfigs ~= nil and not isTableOf(config.ruleconfigs, "string") then
		failField("ruleconfigs", "must be a table with string keys")
	end
	if config.rules ~= nil and not isArray(config.rules) then
		failField("rules", "must be an array of lint rules")
	end
	if config.overrides ~= nil and not isArray(config.overrides) then
		failField("overrides", "must be an array")
	end

	if config.extends ~= nil then
		if not isArray(config.extends) then
			failField("extends", "must be an array of configs or paths")
		end
		for index, entry in config.extends :: { unknown } do
			if typeof(entry) ~= "string" and typeof(entry) ~= "table" then
				failField(`extends[{index}]`, `must be a config table or a path (got {typeof(entry)})`)
			end
		end
	end

	if isOverride and config.paths == nil then
		failField("paths", "is required in an override")
	elseif config.paths ~= nil then
		if not isOverride then
			fail("paths is only valid inside an override")
		end
		if not isArray(config.paths, "string") then
			failField("paths", "must be an array of filepath globs")
		end
	end
end

local function isSharedConfigFile(configPath: pathLib.Pathlike): boolean
	return pathLib.basename(configPath) == ".config.luau"
end

-- `.config.luau` is shared with Luau and other tools, so its lint config lives
-- under `lute.lint`. Any other config file may return the lint config directly.
-- The config isn't validated here; compose validates it along with the configs it extends.
local function extractConfig(candidate: unknown, configPath: pathLib.Pathlike): unknown
	if typeof(candidate) ~= "table" then
		error(`Lint config '{pathLib.format(configPath)}' must return a table`, 0)
	end
	local config = candidate :: { lute: unknown? }

	if config.lute ~= nil then
		if typeof(config.lute) ~= "table" then
			error(`Lint config '{pathLib.format(configPath)}': lute must be a table`, 0)
		end
		return (config.lute :: { lint: unknown? }).lint or {}
	elseif isSharedConfigFile(configPath) then
		return {}
	end
	return config
end

return {
	assertValidConfig = assertValidConfig,
	extractConfig = extractConfig,
}
