const configUtils = require("./configutils")
const internalTypes = require("./internaltypes")
const luau = require("@std/luau")
const pathLib = require("@std/path")
const tableext = require("@std/tableext")
const types = require("@lint")

type LintConfig = internalTypes.LintConfig
type RuleConfig = internalTypes.RuleConfig
type RuleLoader = internalTypes.RuleLoader
type ComposedConfig = internalTypes.ComposedConfig
type ComposedOverride = internalTypes.ComposedOverride

-- A validated config being composed: the root config, a config it extends, or an override
type Layer = LintConfig & { paths: { string }? }

type State = {
	-- Layers already applied; a layer reached again (e.g. a shared base) is skipped
	applied: { [unknown]: boolean },
	-- Layers currently being applied, to detect cycles
	visiting: { [unknown]: boolean },
	-- Configs loaded from extends paths, keyed by resolved path
	loaded: { [string]: unknown },
	loadRules: RuleLoader,
	-- One message per rule that replaced a different rule with the same name
	warnings: { string },
}

type ApplyLayer = (
	layer: unknown,
	trail: { string },
	file: string?,
	composed: ComposedConfig,
	state: State,
	isOverride: boolean
) -> ()

type ComposeOverride = (override: unknown, trail: { string }, file: string?, state: State) -> ComposedOverride

const compose = {}

const function trailString(trail: { string }): string
	return table.concat(trail, " > ")
end

const function throwFail(trail: { string }, message: string): never
	error(`{trailString(trail)}: {message}`, 0)
end

const function layerLabel(layer: unknown, fallback: string): string
	if typeof(layer) == "table" then
		const name = (layer :: { name: unknown }).name
		if typeof(name) == "string" then
			return name
		end
	end
	return fallback
end

-- Merges one level per rule into `target`: a field `source` sets replaces target's, except `ignores`,
-- which append. `target.ignores` may be a layer's own array, so it's copied before appending.
const function mergeRuleConfig(target: RuleConfig, source: RuleConfig)
	const ignores = target.ignores
	tableext.combine(target :: { [string]: unknown }, source :: { [string]: unknown })
	if ignores ~= nil and source.ignores ~= nil then
		const appended = table.clone(ignores)
		tableext.extend(appended, source.ignores)
		target.ignores = appended
	end
end

const function loadExtendsPath(entry: string, fromFile: string, state: State, trail: { string }): (unknown, string)
	const ok, resolved = pcall(luau.resolveModule, entry, fromFile)
	if not ok then
		throwFail(trail, `could not resolve extends entry '{entry}': {resolved}`)
	end
	-- Normalized like the root config's path, so the same file always maps to the same key
	const resolvedPath = pathLib.format(pathLib.resolve(resolved))

	if const cached = state.loaded[resolvedPath] then
		return cached, resolvedPath
	end

	const loadedOk, loaded = pcall(luau.loadModule, resolvedPath, nil)
	if not loadedOk then
		throwFail(trail, `failed to load extends entry '{entry}': {loaded}`)
	end
	state.loaded[resolvedPath] = loaded
	return loaded, resolvedPath
end

const function newComposed(): ComposedConfig
	return {
		ignores = {},
		globals = {},
		ruleconfigs = {},
		rules = {},
		overrides = {},
		ruleSources = {},
	}
end

const function warnReplaced(warnings: { string }, ruleName: string, source: string, replaced: string)
	table.insert(warnings, `rule '{ruleName}' from {source} replaces the one from {replaced}`)
end

-- Adds a rule unless the same rule object is already present. A different rule with the same name
-- replaces the earlier one, along with the ruleconfigs set for it so far, since those were written
-- for the replaced implementation.
function compose.addRule(composed: ComposedConfig, rule: types.LintRule, source: string, warnings: { string })
	if const declared = composed.ruleSources[rule.name] then
		if declared.rule == rule then
			return
		end
		const index = table.find(composed.rules, declared.rule)
		assert(index, "every rule in ruleSources is in rules")
		table.remove(composed.rules, index)
		composed.ruleconfigs[rule.name] = nil
		warnReplaced(warnings, rule.name, source, declared.source)
	end
	table.insert(composed.rules, rule)
	composed.ruleSources[rule.name] = { rule = rule, source = source }
end

-- Removes `rule`'s name from `overrides`, along with the ruleconfigs for it once a different rule
-- with that name has been replaced, here or in an enclosing layer
const function replaceInOverrides(
	overrides: { ComposedOverride },
	rule: types.LintRule,
	source: string,
	warnings: { string },
	replacedAbove: boolean
)
	for _, override in overrides do
		local replaced = replacedAbove
		if const declared = override.ruleSources[rule.name] then
			const index = table.find(override.rules, declared.rule)
			assert(index, "every rule in ruleSources is in rules")
			table.remove(override.rules, index)
			override.ruleSources[rule.name] = nil
			if declared.rule ~= rule then
				warnReplaced(warnings, rule.name, source, declared.source)
				replaced = true
			end
		end
		if replaced then
			override.ruleconfigs[rule.name] = nil
		end
		replaceInOverrides(override.overrides, rule, source, warnings, replaced)
	end
end

-- Adds a rule that takes precedence over every layer of `composed`, overrides included. It replaces
-- any different rule with the same name, along with the ruleconfigs set for that one.
function compose.addFinalRule(composed: ComposedConfig, rule: types.LintRule, source: string, warnings: { string })
	const declared = composed.ruleSources[rule.name]
	compose.addRule(composed, rule, source, warnings)
	replaceInOverrides(composed.overrides, rule, source, warnings, declared ~= nil and declared.rule ~= rule)
end

-- Mutually recursive: a layer composes its overrides, and an override is composed by applying it as a layer
local applyLayer: ApplyLayer
-- lute-lint-ignore(unused_variable)
local composeOverride: ComposeOverride

-- The composed override keeps the overrides nested in it or in presets it extends, which apply only to
-- files that also match its paths
function composeOverride(override: unknown, trail: { string }, file: string?, state: State): ComposedOverride
	const composed = newComposed()
	-- Overrides compose independently of the top-level layers
	const overrideState: State = {
		applied = {},
		visiting = {},
		loaded = state.loaded,
		loadRules = state.loadRules,
		warnings = state.warnings,
	}
	applyLayer(override, trail, file, composed, overrideState, true)
	return {
		-- validation requires paths in an override
		paths = (override :: Layer).paths :: { string },
		ignores = composed.ignores,
		globals = composed.globals,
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
		throwFail(trail, "config extends itself")
	end
	configUtils.assertValidConfig(candidate, trail, isOverride)
	const layer = candidate :: Layer
	state.visiting[layer] = true

	for index, entry in layer.extends or {} do
		local child: unknown, childFile = entry, file
		if typeof(entry) == "string" then
			if file == nil then
				throwFail(
					trail,
					`extends[{index}] is a path, but this config's location is unknown; use require instead`
				)
			else
				child, childFile = loadExtendsPath(entry, file, state, trail)
			end
		end

		const childTrail = table.clone(trail)
		table.insert(childTrail, layerLabel(child, if typeof(entry) == "string" then entry else `extends[{index}]`))
		-- A preset reached through extends is never itself an override
		applyLayer(child, childTrail, childFile, composed, state, false)
	end

	if layer.ignores ~= nil then
		tableext.extend(composed.ignores, layer.ignores)
	end

	if layer.globals ~= nil then
		tableext.deepCombine(composed.globals, layer.globals)
	end

	-- Rules are added before this layer's ruleconfigs, so a rule this layer replaces drops only
	-- the settings earlier layers gave it. rulepaths in configs loaded from a known file resolve
	-- against that file.
	const source = trailString(trail)
	const fileDir = if file ~= nil then pathLib.dirname(file) else nil
	for _, rulepath in layer.rulepaths or {} do
		const resolved = if fileDir ~= nil and not pathLib.isAbsolute(rulepath)
			then pathLib.format(pathLib.resolve(fileDir, rulepath))
			else rulepath
		for _, loaded in state.loadRules(resolved) do
			compose.addRule(composed, loaded.rule, `{loaded.file} (rulepaths in {source})`, state.warnings)
		end
	end
	for _, rule in layer.rules or {} do
		compose.addRule(composed, rule, source, state.warnings)
	end

	for ruleName, ruleConfig in layer.ruleconfigs or {} do
		const merged: RuleConfig = composed.ruleconfigs[ruleName] or {}
		mergeRuleConfig(merged, ruleConfig)
		composed.ruleconfigs[ruleName] = merged
	end

	for index, override in layer.overrides or {} do
		const overrideTrail = table.clone(trail)
		table.insert(overrideTrail, layerLabel(override, `overrides[{index}]`))
		table.insert(composed.overrides, composeOverride(override, overrideTrail, file, state))
	end

	state.visiting[layer] = nil
	state.applied[layer] = true
end

const function noRuleLoader(path: string): { { rule: types.LintRule, file: string } }
	error(`cannot load rulepaths entry '{path}' without a rule loader`, 0)
end

-- Flattens a lint config and everything it extends into a single config, along with a warning for
-- each rule that replaced a different rule with the same name. `file` is the path the config was
-- loaded from, used to resolve extends paths and rulepaths; `loadRules` loads each rulepaths entry.
function compose.compose(
	config: LintConfig,
	label: string,
	file: string?,
	loadRules: RuleLoader?
): (ComposedConfig, { string })
	const composed = newComposed()
	const state: State = {
		applied = {},
		visiting = {},
		loaded = {},
		loadRules = loadRules or noRuleLoader,
		warnings = {},
	}
	if file ~= nil then
		state.loaded[file] = config
	end
	applyLayer(config, { layerLabel(config, label) }, file, composed, state, false)
	return composed, state.warnings
end

return table.freeze(compose)
