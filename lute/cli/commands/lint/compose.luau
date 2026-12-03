local configUtils = require("./configutils")
local internalTypes = require("./internaltypes")
local luau = require("@std/luau")
local pathLib = require("@std/path")
local types = require("@lint")

type LintConfig = internalTypes.LintConfig
type RuleConfig = internalTypes.RuleConfig

export type ComposedConfig = LintConfig & {
	-- Where each rule in `rules` was declared, for duplicate-name errors
	ruleSources: { [types.LintRule]: string },
}

local compose = {}

local LAYER_KEYS: { [string]: boolean } = {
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

local function isArray(value: unknown): boolean
	if typeof(value) ~= "table" then
		return false
	end
	for key in value :: { [unknown]: unknown } do
		if typeof(key) ~= "number" then
			return false
		end
	end
	return true
end

local function isEmpty(value: { [unknown]: unknown }): boolean
	return next(value) == nil
end

-- Tables merge key by key; arrays, empty tables and non-tables replace.
local function deepMerge(base: unknown, override: unknown): unknown
	if typeof(base) ~= "table" or typeof(override) ~= "table" then
		return override
	end
	if isArray(override) or isEmpty(override :: any) or isArray(base) then
		return override
	end

	local merged = table.clone(base :: { [unknown]: unknown })
	for key, value in override :: { [unknown]: unknown } do
		merged[key] = deepMerge(merged[key], value)
	end
	return merged
end

local function trailString(trail: { string }): string
	return table.concat(trail, " > ")
end

local function fail(trail: { string }, message: string): never
	error(`{trailString(trail)}: {message}`, 0)
end

local function validateLayer(layer: any, trail: { string }, isOverride: boolean)
	if typeof(layer) ~= "table" then
		fail(trail, `config must be a table (got {typeof(layer)})`)
	end
	configUtils.assertValidConfig(layer, if #trail == 1 then nil else `{trailString(trail)}: `)

	if layer.name ~= nil and typeof(layer.name) ~= "string" then
		fail(trail, "name must be a string")
	end

	if layer.extends ~= nil then
		if not isArray(layer.extends) then
			fail(trail, "extends must be an array of configs or paths")
		end
		for index, entry in layer.extends do
			if typeof(entry) ~= "string" and typeof(entry) ~= "table" then
				fail(trail, `extends[{index}] must be a config table or a path (got {typeof(entry)})`)
			end
		end
	end

	if layer.rules ~= nil and not isArray(layer.rules) then
		fail(trail, "rules must be an array of lint rules")
	end

	if layer.overrides ~= nil and not isArray(layer.overrides) then
		fail(trail, "overrides must be an array")
	end

	if not isOverride and layer.paths ~= nil then
		fail(trail, "paths is only valid inside an override")
	end

	for key in layer do
		if typeof(key) ~= "string" or not LAYER_KEYS[key] then
			fail(trail, `unknown key '{key}'`)
		end
	end
end

local function layerLabel(layer: any, fallback: string): string
	return if typeof(layer) == "table" and typeof(layer.name) == "string" then layer.name else fallback
end

local function appendAll<T>(target: { T }, source: { T }?)
	for _, value in source or {} do
		table.insert(target, value)
	end
end

local function mergeRuleConfig(base: RuleConfig?, override: RuleConfig): RuleConfig
	local merged: { [string]: unknown } = if base then table.clone(base :: any) else {}
	for key, value in override :: any do
		if key == "ignores" and merged.ignores ~= nil then
			local ignores = table.clone(merged.ignores :: { string })
			appendAll(ignores, value)
			merged.ignores = ignores
		else
			merged[key] = value
		end
	end
	return merged :: any
end

type State = {
	-- Layers already applied; a layer reached again (e.g. a shared base) is skipped
	applied: { [any]: boolean },
	-- Layers currently being applied, to detect cycles
	visiting: { [any]: boolean },
	-- Configs loaded from extends paths, keyed by resolved path
	loaded: { [string]: any },
}

local function loadExtendsPath(entry: string, fromFile: string, state: State, trail: { string }): (any, string)
	local ok, resolved = pcall(luau.resolveModule, entry, fromFile)
	if not ok then
		fail(trail, `could not resolve extends entry '{entry}': {resolved}`)
	end
	local resolvedPath = pathLib.format(resolved :: any)

	local cached = state.loaded[resolvedPath]
	if cached ~= nil then
		return cached, resolvedPath
	end

	local loadedOk, loaded = pcall(luau.loadModule, resolvedPath, nil)
	if not loadedOk then
		fail(trail, `failed to load extends entry '{entry}': {loaded}`)
	end
	state.loaded[resolvedPath] = loaded
	return loaded, resolvedPath
end

local function newComposed(): ComposedConfig
	return {
		ignores = {},
		globals = {},
		rulepaths = {},
		ruleconfigs = {},
		rules = {},
		overrides = {},
		ruleSources = {},
	} :: any
end

-- Adds a rule unless the same rule object is already present. Different rules
-- that share a name are an error, since rule names key ruleconfigs,
-- suppression comments and reported violations.
function compose.addRule(
	rules: { types.LintRule },
	ruleSources: { [types.LintRule]: string },
	rule: types.LintRule,
	source: string
)
	if ruleSources[rule] ~= nil then
		return
	end
	for _, existing in rules do
		if existing.name == rule.name then
			error(`rule '{rule.name}' is defined by both {ruleSources[existing]} and {source}`, 0)
		end
	end
	table.insert(rules, rule)
	ruleSources[rule] = source
end

local applyLayer: (any, { string }, string?, ComposedConfig, State, boolean) -> ()

-- Returns the composed override followed by the overrides nested in it or in presets it extends. Those
-- apply only to files that also match this override's paths.
local function composeOverride(override: any, trail: { string }, file: string?, state: State): { any }
	local composed = newComposed()
	-- Overrides compose independently of the top-level layers
	local overrideState: State = { applied = {}, visiting = {}, loaded = state.loaded }
	applyLayer(override, trail, file, composed, overrideState, true)

	local presetOverrides = composed.overrides :: { any }
	local composedOverride: any = composed
	composedOverride.paths = override.paths
	composedOverride.overrides = nil

	local result = { composedOverride }
	for _, presetOverride in presetOverrides do
		local within = table.clone(presetOverride.within or {})
		table.insert(within, override.paths)
		presetOverride.within = within
		table.insert(result, presetOverride)
	end
	return result
end

function applyLayer(
	layer: any,
	trail: { string },
	file: string?,
	composed: ComposedConfig,
	state: State,
	isOverride: boolean
)
	if state.applied[layer] then
		return
	end
	if state.visiting[layer] then
		fail(trail, "config extends itself")
	end
	validateLayer(layer, trail, isOverride)
	state.visiting[layer] = true

	for index, entry in layer.extends or {} do
		local child, childFile = entry, file
		if typeof(entry) == "string" then
			if file == nil then
				fail(trail, `extends[{index}] is a path, but this config's location is unknown; use require instead`)
			else
				child, childFile = loadExtendsPath(entry, file, state, trail)
			end
		end

		local childTrail = table.clone(trail)
		table.insert(childTrail, layerLabel(child, if typeof(entry) == "string" then entry else `extends[{index}]`))
		-- A preset reached through extends is never itself an override
		applyLayer(child, childTrail, childFile, composed, state, false)
	end

	appendAll(composed.ignores :: { string }, layer.ignores)

	-- rulepaths in configs loaded from a known file resolve against that file
	for _, rulepath in layer.rulepaths or {} do
		local resolved = if file ~= nil and not pathLib.isAbsolute(rulepath)
			then pathLib.format(pathLib.resolve(pathLib.dirname(file), rulepath))
			else rulepath
		table.insert(composed.rulepaths :: { pathLib.Pathlike }, resolved)
	end

	if layer.globals ~= nil then
		composed.globals = deepMerge(composed.globals, layer.globals) :: any
	end

	local ruleconfigs = composed.ruleconfigs :: { [string]: RuleConfig? }
	for ruleName, ruleConfig in layer.ruleconfigs or {} do
		ruleconfigs[ruleName] = mergeRuleConfig(ruleconfigs[ruleName], ruleConfig)
	end

	local source = trailString(trail)
	for _, rule in layer.rules or {} do
		compose.addRule(composed.rules :: { types.LintRule }, composed.ruleSources, rule, source)
	end

	for index, override in layer.overrides or {} do
		local overrideTrail = table.clone(trail)
		table.insert(overrideTrail, layerLabel(override, `overrides[{index}]`))
		appendAll(composed.overrides :: { any }, composeOverride(override, overrideTrail, file, state))
	end

	state.visiting[layer] = nil
	state.applied[layer] = true
end

-- Flattens a lint config and everything it extends into a single config.
-- `file` is the path the config was loaded from, used to resolve extends paths.
function compose.compose(config: any, label: string, file: string?): ComposedConfig
	local composed = newComposed()
	local state: State = { applied = {}, visiting = {}, loaded = {} }
	if file ~= nil then
		state.loaded[file] = config
	end
	applyLayer(config, { layerLabel(config, label) }, file, composed, state, false)
	return composed
end

return table.freeze(compose)
