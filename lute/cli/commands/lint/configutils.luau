const internalTypes = require("./internaltypes")
const pathLib = require("@std/path")
const tableext = require("@std/tableext")

const CONFIG_KEYS: { [string]: boolean } = {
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

const function isTableOf(value: unknown, keytype: string, valuetype: string?): boolean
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

const function isArrayOf(value: unknown, valuetype: string?): boolean
	if valuetype ~= nil then
		return isTableOf(value, "number", valuetype) and tableext.isArray(value :: { [unknown]: unknown })
	end
	return typeof(value) == "table" and tableext.isArray(value :: { [unknown]: unknown })
end

-- Checks the shape of a lint config: the root config, a config it extends, or an override.
-- `trail` names the config and the configs it was reached through, e.g. { "my-game", "team/x" }.
const function assertValidConfig(candidate: unknown, trail: { string }, isOverride: boolean)
	const label = table.concat(trail, " > ")
	const function throwFail(message: string): never
		error(`{label}: {message}`, 0)
	end
	-- The root config's fields are named by where they live in .config.luau
	const fieldPrefix = if #trail == 1 then "config.lute.lint." else `{label}: `
	const function throwFieldFail(field: string, message: string): never
		error(`{fieldPrefix}{field} {message}`, 0)
	end

	if typeof(candidate) ~= "table" then
		throwFail(`config must be a table (got {typeof(candidate)})`)
	end
	const config = candidate :: { [unknown]: unknown }

	for key in config do
		if typeof(key) ~= "string" or not CONFIG_KEYS[key] then
			throwFail(`unknown key '{key}'`)
		end
	end

	if config.name ~= nil and typeof(config.name) ~= "string" then
		throwFieldFail("name", "must be a string")
	end
	if config.ignores ~= nil and not isArrayOf(config.ignores, "string") then
		throwFieldFail("ignores", "must be an array of filepath globs")
	end
	if config.globals ~= nil and not isTableOf(config.globals, "string") then
		throwFieldFail("globals", "must be a table with string keys")
	end
	if config.rulepaths ~= nil and not isArrayOf(config.rulepaths, "string") then
		throwFieldFail("rulepaths", "must be an array of filepath globs")
	end
	if config.ruleconfigs ~= nil and not isTableOf(config.ruleconfigs, "string") then
		throwFieldFail("ruleconfigs", "must be a table with string keys")
	end
	if config.rules ~= nil and not isArrayOf(config.rules) then
		throwFieldFail("rules", "must be an array of lint rules")
	end
	if config.overrides ~= nil and not isArrayOf(config.overrides) then
		throwFieldFail("overrides", "must be an array")
	end

	if config.extends ~= nil then
		if not isArrayOf(config.extends) then
			throwFieldFail("extends", "must be an array of configs or paths")
		end
		for index, entry in config.extends :: { unknown } do
			if typeof(entry) ~= "string" and typeof(entry) ~= "table" then
				throwFieldFail(`extends[{index}]`, `must be a config table or a path (got {typeof(entry)})`)
			end
		end
	end

	if isOverride and config.paths == nil then
		throwFieldFail("paths", "is required in an override")
	elseif config.paths ~= nil then
		if not isOverride then
			throwFail("paths is only valid inside an override")
		end
		if not isArrayOf(config.paths, "string") then
			throwFieldFail("paths", "must be an array of filepath globs")
		end
		if #(config.paths :: { string }) == 0 then
			throwFieldFail("paths", "must contain at least one glob")
		end
	end
end

const function isSharedConfigFile(configPath: pathLib.Pathlike): boolean
	return pathLib.basename(configPath) == ".config.luau"
end

-- `.config.luau` is shared with Luau and other tools, so its lint config lives
-- under `lute.lint`. Any other config file may return the lint config directly.
-- The config isn't validated here; compose validates it along with the configs it extends.
const function extractConfig(candidate: unknown, configPath: pathLib.Pathlike): internalTypes.LintConfig
	if typeof(candidate) ~= "table" then
		error(`Lint config '{pathLib.format(configPath)}' must return a table`, 0)
	end
	const config = candidate :: { lute: unknown? }

	if config.lute ~= nil then
		if typeof(config.lute) ~= "table" then
			error(`Lint config '{pathLib.format(configPath)}': lute must be a table`, 0)
		end
		return ((config.lute :: { lint: unknown? }).lint or {}) :: internalTypes.LintConfig
	elseif isSharedConfigFile(configPath) then
		return {}
	end
	return config :: internalTypes.LintConfig
end

return {
	assertValidConfig = assertValidConfig,
	extractConfig = extractConfig,
}
