const compose = require("./compose")
local configUtils = require("./configutils")
local fs = require("@std/fs")
local internalTypes = require("./internaltypes")
local luau = require("@std/luau")
local parseIgnores = require("../lib/parseIgnores")
local pathLib = require("@std/path")
local process = require("@std/process")
local suppression = require("./suppression")
local syntax = require("@std/syntax")
local tableext = require("@std/tableext")
local types = require("@lint")

local DEFAULT_RULES = {
	"almost_swapped",
	"constant_table_comparison",
	"divide_by_zero",
	"duplicate_keys",
	"empty_if_block",
	"empty_loop",
	"global_function_in_scope",
	"ifs_same_cond",
	"parenthesized_conditions",
	"suspicious_reverse_loop",
	"unused_variable",
}

local function lintRuleError(rule: unknown): string?
	if not rule then
		return "failed to require"
	end

	if typeof(rule) ~= "table" then
		return "must return a table"
	end

	if typeof(rule.name) ~= "string" then
		return "must return a table with a 'name' string property"
	end

	if typeof((rule :: { lint: unknown }).lint) ~= "function" then -- LUAUFIX: rule got refined to { read name : string } so accessing prop lint errors
		return "must return a table with a 'lint' function property"
	end

	return nil
end

local function loadLintRule(path: string, loadErrors: { string }): types.LintRule?
	local loaded = luau.loadModule(path)
	if local err = lintRuleError(loaded) then
		table.insert(loadErrors, `Error loading lint rule from {path}: {err}`)
		return nil
	end
	return loaded
end

-- Rules bundled with lute that have been loaded. A custom rule that replaces one of these keeps the
-- ruleconfigs set for its name, unlike one that replaces another custom rule.
const bundledRules: { [types.LintRule]: boolean } = {}

local function registerRule(
	rule: types.LintRule,
	ruleConfigs: internalTypes.RuleConfigurations,
	rules: { types.LintRule },
	definitions: internalTypes.RuleDefinitions,
	-- rules turned off at the top level, which an override can turn back on
	offRules: { [string]: types.LintRule }
)
	definitions[rule.name] = rule
	if ruleConfigs[rule.name] == nil then
		ruleConfigs[rule.name] = {}
	end
	if ruleConfigs[rule.name].off then
		if offRules[rule.name] == nil then
			offRules[rule.name] = rule
		end
		return
	end

	table.insert(rules, rule)
end

-- Lists the rule files under `path` depth-first in sorted order, so rules load in the same order on every machine
local function collectRuleFiles(path: string, ruleFiles: { string })
	if fs.metadata(path).type == "dir" then
		local initPath = pathLib.format(pathLib.join(path, "init.luau"))
		if fs.exists(initPath) then
			table.insert(ruleFiles, initPath)
		else
			local names: { string } = {}
			for _, entry in fs.listDirectory(path) do
				table.insert(names, entry.name)
			end
			table.sort(names)
			for _, name in names do
				collectRuleFiles(pathLib.format(pathLib.join(path, name)), ruleFiles)
			end
		end
	elseif pathLib.extname(path) == ".luau" then
		table.insert(ruleFiles, path)
	end
end

-- Returns a loader for rulepaths entries and --rules. Each rule file loads once, so a file reached
-- through two entries is the same rule rather than two rules with the same name.
local function ruleLoader(loadErrors: { string }): internalTypes.RuleLoader
	const loaded: { [string]: types.LintRule | false } = {}
	return function(path: string): { { rule: types.LintRule, file: string } }
		assert(fs.exists(path), `Lint rule at path '{path}' does not exist`)
		const ruleFiles = {}
		collectRuleFiles(pathLib.format(pathLib.resolve(path)), ruleFiles)
		const rules = {}
		for _, ruleFile in ruleFiles do
			if loaded[ruleFile] == nil then
				loaded[ruleFile] = loadLintRule(ruleFile, loadErrors) or false
			end
			if const rule = loaded[ruleFile] then
				table.insert(rules, { rule = rule, file = ruleFile })
			end
		end
		return rules
	end
end

local function loadDefaultRule(ruleName: string): types.LintRule
	local path = `./rules/{ruleName}`
	local rule: types.LintRule = require(path) :: any -- Anycast to silence error from dynamic require
	assert(lintRuleError(rule) == nil, `Invalid default lint rule: {path}`)
	bundledRules[rule] = true
	return rule
end

local function loadOffByDefaultRule(ruleName: string): types.LintRule?
	-- Bundled rule names are plain identifiers; reject path characters like `/` or `..` before interpolating into `./rules/{ruleName}`.
	if not ruleName:match("^[%w_]+$") then
		return nil
	end
	local ok, rule = pcall(function()
		return require(`./rules/{ruleName}`) :: any -- Anycast to silence error from dynamic require
	end)
	if ok and lintRuleError(rule) == nil then
		bundledRules[rule] = true
		return rule
	end
	return nil
end

type fix = internalTypes.fix

local function applySuggestedFixes(source: string, fixes: { fix }): string
	local lines = source:split("\n")

	-- Sort fixes by starting location descending to avoid messing up locations of earlier fixes
	table.sort(fixes, function(a: fix, b: fix)
		return b.location < a.location
	end)

	for _, fix in fixes do
		local beginLine = fix.location.beginLine
		local endLine = fix.location.endLine
		local beginColumn = fix.location.beginColumn
		local endColumn = fix.location.endColumn

		if beginLine == endLine then
			-- Single-line fix
			local line = lines[beginLine]
			lines[beginLine] = line:sub(1, beginColumn - 1) .. fix.replacement .. line:sub(endColumn)
		else
			-- Multi-line fix
			local firstLine = lines[beginLine]
			local lastLine = lines[endLine]

			lines[beginLine] = firstLine:sub(1, beginColumn - 1) .. fix.replacement .. lastLine:sub(endColumn)

			-- Remove the lines that were replaced
			for i = beginLine + 1, endLine do
				lines[i] = nil -- this is cheaper than doing table.remove, but we need to handle the resulting holes later
			end
		end
	end

	local newLines: { string } = {}
	for _, line in lines do -- we rely on the assumption that we'll see the entries in the same order they were created in the array
		table.insert(newLines, line)
	end

	return table.concat(newLines, "\n")
end

local lintCore = {}

-- Loads the config at `configPath` and flattens everything it extends, returning it with a warning
-- for each rule that replaced a different rule with the same name
function lintCore.loadConfig(
	configPath: pathLib.Pathlike,
	VERBOSE: boolean,
	loadRules: internalTypes.RuleLoader
): (internalTypes.ComposedConfig, { string })
	if not fs.exists(configPath) then
		return compose.compose({}, "config", nil, loadRules)
	end

	const absolutePath = pathLib.format(pathLib.resolve(configPath))
	const success, loadedConfig = pcall(luau.loadModule, absolutePath, nil)
	if not success then
		error(`Error loading lint config '{absolutePath}':\n{loadedConfig}`, 0)
	end
	if VERBOSE then
		print(`Loaded lint config '{absolutePath}'`)
	end

	const lintConfig = configUtils.extractConfig(loadedConfig, absolutePath)
	return compose.compose(lintConfig, pathLib.basename(absolutePath) or "config", absolutePath, loadRules)
end

local function mergeIgnoreData(
	base: parseIgnores.GitignoreData?,
	override: parseIgnores.GitignoreData?
): parseIgnores.GitignoreData?
	if override == nil then
		return base
	end

	if base == nil then
		return tableext.deepClone(override)
	end

	tableext.extend(base.ignores, override.ignores)
	tableext.extend(base.whitelists, override.whitelists)

	return base
end

type FlatOverride = {
	override: internalTypes.ComposedOverride,
	-- paths of every enclosing override; the file must match one glob from each
	within: { { string } },
	-- every enclosing override, outermost first
	enclosing: { internalTypes.ComposedOverride },
}

-- Lists each override followed by the overrides nested in it, so nested overrides merge after their parent
local function flattenOverrides(
	overrides: { internalTypes.ComposedOverride },
	within: { { string } },
	enclosing: { internalTypes.ComposedOverride },
	flattened: { FlatOverride }
)
	for _, override in overrides do
		table.insert(flattened, { override = override, within = within, enclosing = enclosing })
		if local inner = override.overrides then
			local nestedWithin = table.clone(within)
			table.insert(nestedWithin, override.paths)
			local nestedEnclosing = table.clone(enclosing)
			table.insert(nestedEnclosing, override)
			flattenOverrides(inner, nestedWithin, nestedEnclosing, flattened)
		end
	end
end

function lintCore.lintString(
	source: string,
	lintRules: { types.LintRule },
	inputFilePath: pathLib.Path?,
	configData: internalTypes.RuleConfigData,
	VERBOSE: boolean
): ({ types.LintViolation }, boolean)
	if VERBOSE then
		print(`Parsing input {if inputFilePath then `file '{inputFilePath}'` else "string"}`)
	end
	local parseResult = syntax.parse(source)
	local cst = parseResult.root

	if VERBOSE then
		print(`Parsing global lint ignores in input {if inputFilePath then `file '{inputFilePath}'` else "string"}`)
	end
	local isSuppressed = suppression.checker(cst)

	if VERBOSE then
		print("Applying lint rules")
	end
	local violations: { types.LintViolation } = {}
	local failed = false
	for _, rule in lintRules do
		if inputFilePath then
			-- check if rule-specific ignores omit the current path
			local ruleIgnores = configData.ruleIgnores[rule.name]
			if ruleIgnores ~= nil and parseIgnores.isIgnored(ruleIgnores, pathLib.format(inputFilePath), false) then
				continue
			end
		end

		local ruleConfig = configData.ruleConfigs[rule.name]
		-- Rules turned off in the top-level config are never registered, but an override can also turn one off
		if ruleConfig.off then
			continue
		end
		local context: types.RuleContext = {
			globals = configData.globals,
			options = if ruleConfig.options then ruleConfig.options else {},
			eof = parseResult.eof,
		}

		local success, err = pcall(rule.lint, cst, inputFilePath, context)
		local overwrittenSeverity = ruleConfig.severity
		local suppressible = ruleConfig.suppressible ~= false
		if success then
			-- On success, err contains the returned violations
			for _, violation in err do
				if not suppressible or not isSuppressed(violation) then
					violation.severity = if overwrittenSeverity then overwrittenSeverity else violation.severity
					table.insert(violations, violation)
				end
			end
		else
			print(`Error applying lint rule '{rule.name}': {err}`)
			failed = true
		end
	end

	table.sort(
		violations,
		function(a: types.LintViolation, b: types.LintViolation) -- LUAUFIX: bidirectional inference should mean that annotations on a and b aren't needed
			return a.location < b.location
		end
	)

	return violations, failed
end

function lintCore.mergeConfigs(
	base: internalTypes.ResolvedFileConfig,
	override: internalTypes.ResolvedOverride
): internalTypes.ResolvedFileConfig
	-- clone base so merging doesn't affect it; rules are compared by identity, so they're not deep cloned
	local clonedBase: internalTypes.ResolvedFileConfig = {
		globals = tableext.deepClone(base.globals),
		ignoreData = if base.ignoreData ~= nil then tableext.deepClone(base.ignoreData) else nil,
		ruleIgnores = tableext.deepClone(base.ruleIgnores),
		ruleConfigs = tableext.deepClone(base.ruleConfigs),
		rules = table.clone(base.rules),
		definitions = table.clone(base.definitions),
	}

	-- An override rule replaces a different rule with the same name for the override's files. Replacing
	-- a custom rule also drops the settings it had, so only the override's own settings apply.
	for _, rule in override.rules do
		const replaced = clonedBase.definitions[rule.name]
		if replaced ~= rule then
			if replaced ~= nil then
				if const index = table.find(clonedBase.rules, replaced) then
					table.remove(clonedBase.rules, index)
				end
				if not bundledRules[replaced] then
					clonedBase.ruleConfigs[rule.name] = nil
					clonedBase.ruleIgnores[rule.name] = nil
				end
			end
			clonedBase.definitions[rule.name] = rule
		end
		if not table.find(clonedBase.rules, rule) then
			table.insert(clonedBase.rules, rule)
		end
	end

	tableext.combine<<string, unknown>>(clonedBase.globals, override.globals or {})
	clonedBase.ignoreData = mergeIgnoreData(clonedBase.ignoreData, override.ignoreData)
	for rule, overrideRuleIgnores in override.ruleIgnores do
		clonedBase.ruleIgnores[rule] = mergeIgnoreData(clonedBase.ruleIgnores[rule], overrideRuleIgnores)
	end
	for rule, overrideRuleConfig in override.ruleConfigs do
		local baseRuleConfig = clonedBase.ruleConfigs[rule]
		if baseRuleConfig == nil then
			clonedBase.ruleConfigs[rule] = tableext.deepClone(overrideRuleConfig)
		else
			-- figure out cast alterntive here
			tableext.combine(baseRuleConfig :: any, overrideRuleConfig :: any)
		end
	end
	for _, rule in override.rules do
		if clonedBase.ruleConfigs[rule.name] == nil then
			clonedBase.ruleConfigs[rule.name] = {}
		end
	end

	return clonedBase
end

function lintCore.resolveFileConfig(
	file: pathLib.Pathlike,
	lintRules: { types.LintRule },
	configData: internalTypes.GlobalRuleConfigData
): internalTypes.ResolvedFileConfig
	-- a file paths final rule config is:
	-- 		if override applies to it (latest override in list of overrides:
	-- 			merge of global config with override's config (we want to be particular about wht level we merge i.e not a full deep merge, but not a surface level merge either)
	-- 			i think it should be manual:
	--				ignores join (maybe, or should we override?)
	--				globals merge (with identical keys in the override taking precedence)
	--				ruleconfigs merge (with identical keys in the latter taking precedence)
	--				joins are joined with global

	local resolvedConfigData: internalTypes.ResolvedFileConfig = {
		globals = tableext.deepClone(configData.globals),
		ignoreData = nil,
		ruleIgnores = tableext.deepClone(configData.ruleIgnores),
		ruleConfigs = tableext.deepClone(configData.ruleConfigs),
		rules = table.clone(lintRules),
		definitions = table.clone(configData.definitions),
	}

	local isDirectory = fs.type(file) == "dir"
	local absolutePath = pathLib.resolve(file)

	for _, override in configData.overrides do
		-- Like ignores, override paths are relative to the directory of the config that declares them
		local relativePath = pathLib.format(pathLib.relative(override.location, absolutePath))
		local function matchesGlob(glob: parseIgnores.Glob): boolean
			return parseIgnores.matchesGlob(glob, relativePath, isDirectory)
		end
		local function matchesAny(globs: { parseIgnores.Glob }): boolean
			return tableext.any(globs, matchesGlob)
		end

		if matchesAny(override.paths) and tableext.all(override.within, matchesAny) then
			resolvedConfigData = lintCore.mergeConfigs(resolvedConfigData, override)
		end
	end

	return resolvedConfigData
end

function lintCore.lintFile(
	inputFilePath: pathLib.Path,
	lintRules: { types.LintRule },
	autofixEnabled: boolean,
	configData: internalTypes.GlobalRuleConfigData,
	verbose: boolean
): ({ types.LintViolation }, boolean)
	if verbose then
		print(`Reading input file '{inputFilePath}'`)
	end
	local resolvedConfig = lintCore.resolveFileConfig(pathLib.format(inputFilePath), lintRules, configData)
	if
		resolvedConfig.ignoreData ~= nil
		and parseIgnores.isIgnored(resolvedConfig.ignoreData, pathLib.format(inputFilePath), false)
	then
		return {}, false
	end

	local fileContent = fs.readFileToString(inputFilePath)

	local violations, failed =
		lintCore.lintString(fileContent, resolvedConfig.rules, inputFilePath, resolvedConfig, verbose)

	if not autofixEnabled then
		return violations, failed
	end

	local hasSuggestedFixes = tableext.any(violations, function(violation)
		return violation.suggestedfix ~= nil
	end)

	if not hasSuggestedFixes then
		return violations, failed
	end

	if verbose then
		print(`Applying suggested fixes to file '{inputFilePath}'`)
	end

	local fixes: { fix } = {}
	for _, violation in violations do
		if violation.suggestedfix ~= nil then
			local fixLocation = violation.suggestedfix.location or violation.location
			table.insert(fixes, { location = fixLocation, replacement = violation.suggestedfix.fix })
		end
	end

	local newContent = applySuggestedFixes(fileContent, fixes)

	fs.writeStringToFile(inputFilePath, newContent)

	local fixedViolations, fixedFailed =
		lintCore.lintString(newContent, resolvedConfig.rules, inputFilePath, resolvedConfig, verbose)
	return fixedViolations, failed or fixedFailed
end

function lintCore.initialize(
	passedConfigVal: string?,
	noDefaults: boolean,
	rulePath: string?,
	VERBOSE: boolean
): (
	{ types.LintRule },
	internalTypes.GlobalRuleConfigData,
	parseIgnores.GitignoreData,
	{ string },
	{ string }
)
	if passedConfigVal and fs.type(passedConfigVal) ~= "file" then
		print(`Error: Configuration path must point to a file, not {fs.type(passedConfigVal)}`)
		process.exit(1)
	end

	local configPath: pathLib.Pathlike = if passedConfigVal
		then passedConfigVal
		else pathLib.join(process.cwd(), ".config.luau")
	local rootLocation = if fs.exists(configPath)
		then pathLib.format(pathLib.resolve(pathLib.dirname(configPath)))
		else pathLib.format(process.cwd())

	local loadErrors: { string } = {}
	const loadRules = ruleLoader(loadErrors)
	const lintConfig, warnings = lintCore.loadConfig(configPath, VERBOSE, loadRules)

	-- --rules is the last layer: its rules replace any rule with the same name, in overrides too
	if rulePath then
		if VERBOSE then
			print(`Loading lint rule(s) from '{rulePath}'`)
		end
		for _, loaded in loadRules(rulePath) do
			compose.addFinalRule(lintConfig, loaded.rule, `{loaded.file} (--rules)`, warnings)
		end
	end

	local lintRules: { types.LintRule } = {}
	local ruleConfigurations: internalTypes.RuleConfigurations = {}
	local ruleIgnoreData: internalTypes.RuleIgnores = {}
	const definitions: internalTypes.RuleDefinitions = {}
	const offRules: { [string]: types.LintRule } = {}

	for ruleName, ruleConfig in lintConfig.ruleconfigs do
		ruleConfigurations[ruleName] = ruleConfig
		if const ignores = ruleConfig.ignores then
			ruleIgnoreData[ruleName] = parseIgnores.parseIgnoreContents(rootLocation, ignores)
		end
	end

	-- A custom rule with the same name as a bundled rule replaces it
	if noDefaults then
		if VERBOSE then
			print("Default lint rules have been disabled.")
		end
	else
		for _, ruleName in DEFAULT_RULES do
			if const custom = lintConfig.ruleSources[ruleName] then
				if VERBOSE then
					print(`Rule '{ruleName}' from {custom.source} replaces the bundled rule`)
				end
			else
				registerRule(loadDefaultRule(ruleName), ruleConfigurations, lintRules, definitions, offRules)
			end
		end
	end

	for _, rule in lintConfig.rules do
		registerRule(rule, ruleConfigurations, lintRules, definitions, offRules)
	end
	for ruleName, ruleConfig in lintConfig.ruleconfigs do
		if ruleConfig.off == false and definitions[ruleName] == nil then
			if const rule = loadOffByDefaultRule(ruleName) then
				registerRule(rule, ruleConfigurations, lintRules, definitions, offRules)
			end
		end
	end

	local globalIgnores = if lintConfig.ignores ~= nil then lintConfig.ignores else {}
	local globalIgnoreData = parseIgnores.parseIgnoreContents(rootLocation, globalIgnores)
	local overrides: { FlatOverride } = {}
	flattenOverrides(lintConfig.overrides or {}, {}, {}, overrides)
	local resolvedOverrides: { internalTypes.ResolvedOverride } = {}
	for _, entry in overrides do
		local override = entry.override
		local overrideRules = table.clone(override.rules)
		local overrideRuleConfigs: internalTypes.RuleConfigurations = {}
		local overrideRuleIgnores: internalTypes.RuleIgnores = {}
		local overrideIgnoreData = if override.ignores ~= nil
			then parseIgnores.parseIgnoreContents(rootLocation, override.ignores)
			else nil
		local globPaths = tableext.map(override.paths, function(path)
			return parseIgnores.parseGlob(path)
		end)
		local withinGlobs: { { parseIgnores.Glob } } = {}
		for _, paths in entry.within do
			table.insert(
				withinGlobs,
				tableext.map(paths, function(path)
					return parseIgnores.parseGlob(path)
				end)
			)
		end

		-- The closest enclosing override's rule with this name, which this override's rule replaces in its files
		const function enclosingSource(ruleName: string): { rule: types.LintRule, source: string }?
			for index = #entry.enclosing, 1, -1 do
				if const declared = entry.enclosing[index].ruleSources[ruleName] then
					return declared
				end
			end
			return nil
		end
		for _, rule in override.rules do
			const replaced = enclosingSource(rule.name) or lintConfig.ruleSources[rule.name]
			if replaced ~= nil and replaced.rule ~= rule then
				table.insert(
					warnings,
					`rule '{rule.name}' from {override.ruleSources[rule.name].source} replaces the one from {replaced.source} in the files it applies to`
				)
			elseif replaced == nil and VERBOSE and definitions[rule.name] ~= nil then
				print(
					`Rule '{rule.name}' from {override.ruleSources[rule.name].source} replaces the bundled rule in the files it applies to`
				)
			end
		end

		for ruleName, ruleConfig in override.ruleconfigs do
			overrideRuleConfigs[ruleName] = ruleConfig
			if const ignores = ruleConfig.ignores then
				overrideRuleIgnores[ruleName] = parseIgnores.parseIgnoreContents(rootLocation, ignores)
			end
			-- `off = false` turns back on a rule that's off at the top level, or a bundled rule that's off by default
			if
				ruleConfig.off == false
				and override.ruleSources[ruleName] == nil
				and enclosingSource(ruleName) == nil
			then
				const rule = if definitions[ruleName] ~= nil then offRules[ruleName] else loadOffByDefaultRule(ruleName)
				if rule ~= nil and not table.find(overrideRules, rule) then
					table.insert(overrideRules, rule)
				end
			end
		end

		local resolvedOverride: internalTypes.ResolvedOverride = {
			location = rootLocation,
			paths = globPaths,
			within = withinGlobs,
			rules = overrideRules,
			ignoreData = overrideIgnoreData,
			globals = if override.globals ~= nil then override.globals else {},
			ruleConfigs = overrideRuleConfigs,
			ruleIgnores = overrideRuleIgnores,
		}
		table.insert(resolvedOverrides, resolvedOverride)
	end

	local configContextData: internalTypes.GlobalRuleConfigData = {
		globals = if lintConfig.globals ~= nil then lintConfig.globals else {},
		ruleConfigs = ruleConfigurations,
		ruleIgnores = ruleIgnoreData,
		overrides = resolvedOverrides,
		definitions = definitions,
	}

	return lintRules, configContextData, globalIgnoreData, loadErrors, warnings
end

return table.freeze(lintCore)
