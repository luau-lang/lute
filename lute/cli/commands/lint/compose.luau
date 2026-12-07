local configUtils = require("./configutils")
local internalTypes = require("./internaltypes")
local luau = require("@std/luau")
local pathLib = require("@std/path")
local tableext = require("@std/tableext")
local types = require("@lint")

type LintConfig = internalTypes.LintConfig
type RuleConfig = internalTypes.RuleConfig

-- A config with everything it extends applied, so its list and table fields are always present
export type ComposedConfig = {
	ignores: { string },
	globals: types.GlobalsConfig,
	rulepaths: { pathLib.Pathlike },
	ruleconfigs: { [string]: RuleConfig? },
	rules: { types.LintRule },
	overrides: { ComposedOverride },
	-- Where each rule in `rules` was declared, for duplicate-name errors
	ruleSources: { [types.LintRule]: string },
}

export type ComposedOverride = ComposedConfig & { paths: { string } }

-- A validated config being composed: the root config, a config it extends, or an override
type Layer = LintConfig & { paths: { string }? }

type State = {
	-- Layers already applied; a layer reached again (e.g. a shared base) is skipped
	applied: { [unknown]: boolean },
	-- Layers currently being applied, to detect cycles
	visiting: { [unknown]: boolean },
	-- Configs loaded from extends paths, keyed by resolved path
	loaded: { [string]: unknown },
}

type ApplyLayer = (
	layer: unknown,
	trail: { string },
	file: string?,
	composed: ComposedConfig,
	state: State,
	isOverride: boolean
) -> ()

local compose = {}

local function isEmpty(value: { [unknown]: unknown }): boolean
	return next(value) == nil
end

-- tableext.combine only merges one level, and globals need nested tables merged too.
-- Tables merge key by key; arrays, empty tables and non-tables replace.
local function deepMerge(base: unknown, override: unknown): unknown
	if typeof(base) ~= "table" or typeof(override) ~= "table" then
		return override
	end
	local baseTable = base :: { [unknown]: unknown }
	local overrideTable = override :: { [unknown]: unknown }
	if configUtils.isArray(overrideTable) or isEmpty(overrideTable) or configUtils.isArray(baseTable) then
		return override
	end

	local merged = table.clone(baseTable)
	for key, value in overrideTable do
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

local function layerLabel(layer: unknown, fallback: string): string
	if typeof(layer) == "table" then
		local name = (layer :: { name: unknown }).name
		if typeof(name) == "string" then
			return name
		end
	end
	return fallback
end

-- Merges one level per rule: a field the override sets replaces the base's, except `ignores`, which
-- append. Cloning `base` shallowly is enough, since nested values are replaced rather than edited.
local function mergeRuleConfig(base: RuleConfig?, override: RuleConfig): RuleConfig
	local merged: { [string]: unknown } = table.clone((base or {}) :: { [string]: unknown })
	for key, value in override :: { [string]: unknown } do
		if key == "ignores" and merged.ignores ~= nil then
			local ignores = table.clone(merged.ignores :: { string })
			tableext.extend(ignores, value :: { string })
			merged.ignores = ignores
		else
			merged[key] = value
		end
	end
	return merged :: RuleConfig
end

local function loadExtendsPath(entry: string, fromFile: string, state: State, trail: { string }): (unknown, string)
	local ok, resolved = pcall(luau.resolveModule, entry, fromFile)
	if not ok then
		fail(trail, `could not resolve extends entry '{entry}': {resolved}`)
	end
	-- Normalized like the root config's path, so the same file always maps to the same key
	local resolvedPath = pathLib.format(pathLib.resolve(resolved))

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
	}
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

local applyLayer: ApplyLayer

-- The composed override keeps the overrides nested in it or in presets it extends, which apply only to
-- files that also match its paths
local function composeOverride(override: unknown, trail: { string }, file: string?, state: State): ComposedOverride
	local composed = newComposed()
	-- Overrides compose independently of the top-level layers
	local overrideState: State = { applied = {}, visiting = {}, loaded = state.loaded }
	applyLayer(override, trail, file, composed, overrideState, true)
	return {
		-- validation requires paths in an override
		paths = (override :: Layer).paths :: { string },
		ignores = composed.ignores,
		globals = composed.globals,
		rulepaths = composed.rulepaths,
		ruleconfigs = composed.ruleconfigs,
		rules = composed.rules,
		overrides = composed.overrides,
		ruleSources = composed.ruleSources,
	}
end

function applyLayer(
	candidate: unknown,
	trail: { string },
	file: string?,
	composed: ComposedConfig,
	state: State,
	isOverride: boolean
)
	if state.applied[candidate] then
		return
	end
	if state.visiting[candidate] then
		fail(trail, "config extends itself")
	end
	configUtils.assertValidConfig(candidate, trail, isOverride)
	local layer = candidate :: Layer
	state.visiting[layer] = true

	for index, entry in layer.extends or {} do
		local child: unknown, childFile = entry, file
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

	tableext.extend(composed.ignores, layer.ignores or {})

	-- rulepaths in configs loaded from a known file resolve against that file
	for _, rulepath in layer.rulepaths or {} do
		local resolved = if file ~= nil and not pathLib.isAbsolute(rulepath)
			then pathLib.format(pathLib.resolve(pathLib.dirname(file), rulepath))
			else rulepath
		table.insert(composed.rulepaths, resolved)
	end

	if layer.globals ~= nil then
		composed.globals = deepMerge(composed.globals, layer.globals) :: types.GlobalsConfig
	end

	for ruleName, ruleConfig in layer.ruleconfigs or {} do
		if ruleConfig ~= nil then
			composed.ruleconfigs[ruleName] = mergeRuleConfig(composed.ruleconfigs[ruleName], ruleConfig)
		end
	end

	local source = trailString(trail)
	for _, rule in layer.rules or {} do
		compose.addRule(composed.rules, composed.ruleSources, rule, source)
	end

	for index, override in layer.overrides or {} do
		local overrideTrail = table.clone(trail)
		table.insert(overrideTrail, layerLabel(override, `overrides[{index}]`))
		table.insert(composed.overrides, composeOverride(override, overrideTrail, file, state))
	end

	state.visiting[layer] = nil
	state.applied[layer] = true
end

-- Flattens a lint config and everything it extends into a single config.
-- `file` is the path the config was loaded from, used to resolve extends paths.
function compose.compose(config: unknown, label: string, file: string?): ComposedConfig
	local composed = newComposed()
	local state: State = { applied = {}, visiting = {}, loaded = {} }
	if file ~= nil then
		state.loaded[file] = config
	end
	applyLayer(config, { layerLabel(config, label) }, file, composed, state, false)
	return composed
end

return table.freeze(compose)
