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

local function registerRule(
	rule: types.LintRule,
	config: internalTypes.ComposedConfig,
	rootLocation: string,
	rules: { types.LintRule },
	ruleConfigs: internalTypes.RuleConfigurations,
	ruleIgnores: internalTypes.RuleIgnores,
	-- rules turned off by `config`, which an override can turn back on
	offRules: { [string]: types.LintRule }
)
	local ruleConfig: internalTypes.RuleConfig = if config.ruleconfigs ~= nil
		then config.ruleconfigs[rule.name] or {}
		else {}
	ruleConfigs[rule.name] = ruleConfig
	if const ignores = ruleConfig.ignores then
		ruleIgnores[rule.name] = parseIgnores.parseIgnoreContents(rootLocation, ignores)
	end
	if ruleConfig.off then
		if offRules[rule.name] == nil then
			offRules[rule.name] = rule
		end
		return
	end

	table.insert(rules, rule)
end

local function loadLintRules(
	path: string,
	config: internalTypes.ComposedConfig,
	rootLocation: string,
	loadErrors: { string },
	offRules: { [string]: types.LintRule }
): ({ types.LintRule }, internalTypes.RuleConfigurations, internalTypes.RuleIgnores)
	assert(fs.exists(path), `Lint rule at path '{path}' does not exist`)

	local rules, ruleConfigs: internalTypes.RuleConfigurations, ruleIgnores = {}, {}, {}

	local queue: { string } = { path }
	while #queue > 0 do
		local currentPath = table.remove(queue, 1)
		assert(currentPath, "We should never pop from an empty queue")

		if fs.metadata(currentPath).type == "dir" then
			local currentPathObj = pathLib.parse(currentPath)
			local initPath = pathLib.format(pathLib.join(currentPathObj, "init.luau"))
			if fs.exists(initPath) then
				if const rule = loadLintRule(initPath, loadErrors) then
					registerRule(rule, config, rootLocation, rules, ruleConfigs, ruleIgnores, offRules)
				end
			else
				local entries = fs.listDirectory(currentPath)
				local childPaths = tableext.map(entries, function(entry)
					return pathLib.format(pathLib.join(currentPathObj, entry.name))
				end)
				tableext.extend(queue, childPaths)
			end
		elseif pathLib.extname(currentPath) == ".luau" then
			if const rule = loadLintRule(currentPath, loadErrors) then
				registerRule(rule, config, rootLocation, rules, ruleConfigs, ruleIgnores, offRules)
			end
		end
	end

	return rules, ruleConfigs, ruleIgnores
end

local function loadDefaultRules(
	config: internalTypes.ComposedConfig,
	rootLocation: string,
	offRules: { [string]: types.LintRule }
): ({ types.LintRule }, internalTypes.RuleConfigurations, internalTypes.RuleIgnores)
	local rules, ruleConfigs, ruleIgnores = {}, {}, {}
	for _, ruleName in DEFAULT_RULES do
		local path = `./rules/{ruleName}`
		local rule: types.LintRule = require(path) :: any -- Anycast to silence error from dynamic require
		assert(lintRuleError(rule) == nil, `Invalid default lint rule: {path}`)
		registerRule(rule, config, rootLocation, rules, ruleConfigs, ruleIgnores, offRules)
	end
	return rules, ruleConfigs, ruleIgnores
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

-- Loads the config at `configPath` and flattens everything it extends
function lintCore.loadConfig(configPath: pathLib.Pathlike, VERBOSE: boolean): internalTypes.ComposedConfig
	if not fs.exists(configPath) then
		return compose.compose({}, "config", nil)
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
	return compose.compose(lintConfig, pathLib.basename(absolutePath) or "config", absolutePath)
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
}

-- Lists each override followed by the overrides nested in it, so nested overrides merge after their parent
local function flattenOverrides(
	overrides: { internalTypes.ComposedOverride },
	within: { { string } },
	flattened: { FlatOverride }
)
	for _, override in overrides do
		table.insert(flattened, { override = override, within = within })
		if local inner = override.overrides then
			local nestedWithin = table.clone(within)
			table.insert(nestedWithin, override.paths)
			flattenOverrides(inner, nestedWithin, flattened)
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
	-- deep clone base; merge base with override (we don't want to effect the base table)
	local clonedBase: internalTypes.ResolvedFileConfig = tableext.deepClone(base :: any)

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
	tableext.extend(clonedBase.rules, override.rules)

	return clonedBase
end

function lintCore.resolveFileConfig(
	file: pathLib.Pathlike,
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
		rules = {},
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
	local resolvedConfig = lintCore.resolveFileConfig(pathLib.format(inputFilePath), configData)
	if
		resolvedConfig.ignoreData ~= nil
		and parseIgnores.isIgnored(resolvedConfig.ignoreData, pathLib.format(inputFilePath), false)
	then
		return {}, false
	end

	local resolvedRules = table.clone(lintRules)
	tableext.extend(resolvedRules, resolvedConfig.rules)
	resolvedConfig.rules = resolvedRules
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

	const lintConfig = lintCore.loadConfig(configPath, VERBOSE)

	local lintRules: { types.LintRule } = {}
	local ruleConfigurations: internalTypes.RuleConfigurations = {}
	local ruleIgnoreData: internalTypes.RuleIgnores = {}
	local loadErrors: { string } = {}
	const offRules: { [string]: types.LintRule } = {}

	local globalIgnores = if lintConfig.ignores ~= nil then lintConfig.ignores else {}
	local globalIgnoreData = parseIgnores.parseIgnoreContents(rootLocation, globalIgnores)
	local overrides: { FlatOverride } = {}
	flattenOverrides(lintConfig.overrides or {}, {}, overrides)
	-- parse overrides into list of: { paths: { Glob } } & LintConfigData
	-- would like to do this more "type" safely
	local resolvedOverrides: { internalTypes.ResolvedOverride } = {}
	for _, entry in overrides do
		local override = entry.override
		local overrideRules, overrideRuleConfigs, overrideRuleIgnores = {}, {}, {}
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
		-- for each override rulepath
		-- consolidate into single function for reusability; this is repeated elsewhere in file
		for _, path in override.rulepaths or {} do
			local resolvedPath = pathLib.resolve(rootLocation, path)
			local loadedRules, loadedConfigs, loadedIgnoreData =
				loadLintRules(pathLib.format(resolvedPath), lintConfig, rootLocation, loadErrors, offRules)
			tableext.extend(overrideRules, loadedRules)
			tableext.combine(overrideRuleConfigs, loadedConfigs)
			tableext.combine(overrideRuleIgnores, loadedIgnoreData)
		end
		for _, rule in override.rules or {} do
			registerRule(
				rule,
				lintConfig,
				rootLocation,
				overrideRules,
				overrideRuleConfigs,
				overrideRuleIgnores,
				offRules
			)
		end
		for ruleName, ruleConfig in override.ruleconfigs or {} do
			overrideRuleConfigs[ruleName] = ruleConfig
			if ruleConfig.ignores ~= nil then
				overrideRuleIgnores[ruleName] = mergeIgnoreData(
					overrideRuleIgnores[ruleName],
					parseIgnores.parseIgnoreContents(rootLocation, ruleConfig.ignores)
				)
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

	if noDefaults then
		if VERBOSE then
			print("Default lint rules have been disabled.")
		end
	else
		-- add path for each default rule to lintRulePaths
		lintRules, ruleConfigurations, ruleIgnoreData = loadDefaultRules(lintConfig, rootLocation, offRules)
	end

	if rulePath then
		if VERBOSE then
			print(`Loading lint rule(s) from '{rulePath}'`)
		end

		local customRules, customConfigs, customIgnores =
			loadLintRules(rulePath, lintConfig, rootLocation, loadErrors, offRules)
		tableext.extend(lintRules, customRules)
		tableext.combine(ruleConfigurations, customConfigs)
		tableext.combine(ruleIgnoreData, customIgnores)
	end

	-- load local rules from config rules path
	local configuredRulePaths: { pathLib.Pathlike } = if lintConfig.rulepaths then lintConfig.rulepaths else {}
	for _, path in configuredRulePaths do
		local resolvedPath = pathLib.resolve(rootLocation, path)
		local loadedRules, loadedConfigs, loadedIgnoreData =
			loadLintRules(pathLib.format(resolvedPath), lintConfig, rootLocation, loadErrors, offRules)
		tableext.extend(lintRules, loadedRules)
		tableext.combine(ruleConfigurations, loadedConfigs)
		tableext.combine(ruleIgnoreData, loadedIgnoreData)
	end

	-- rules given as values by the config and the configs it extends
	const loadedRuleNames: { [string]: boolean } = {}
	for _, rule in lintRules do
		loadedRuleNames[rule.name] = true
	end
	for _, rule in lintConfig.rules or {} do
		if loadedRuleNames[rule.name] then
			error(
				`rule '{rule.name}' is defined by both {lintConfig.ruleSources[rule.name].source} and a default, --rules or rulepaths rule`,
				0
			)
		end
		registerRule(rule, lintConfig, rootLocation, lintRules, ruleConfigurations, ruleIgnoreData, offRules)
		loadedRuleNames[rule.name] = true
	end
	for ruleName, ruleConfig in lintConfig.ruleconfigs or {} do
		if ruleConfig.off == false and not loadedRuleNames[ruleName] then
			if const rule = loadOffByDefaultRule(ruleName) then
				registerRule(rule, lintConfig, rootLocation, lintRules, ruleConfigurations, ruleIgnoreData, offRules)
			end
		end
	end

	-- an override setting `off = false` turns a rule that's off at the top level back on for its files
	const activeRuleNames: { [string]: boolean } = {}
	for _, rule in lintRules do
		activeRuleNames[rule.name] = true
	end
	for index, entry in overrides do
		const overrideRules = resolvedOverrides[index].rules
		for ruleName, ruleConfig in entry.override.ruleconfigs do
			if const rule = offRules[ruleName] or loadOffByDefaultRule(ruleName) then
				if
					ruleConfig.off == false
					and not activeRuleNames[ruleName]
					and not table.find(overrideRules, rule)
				then
					table.insert(overrideRules, rule)
				end
			end
		end
	end

	local configContextData: internalTypes.GlobalRuleConfigData = {
		globals = if lintConfig.globals ~= nil then lintConfig.globals else {},
		ruleConfigs = ruleConfigurations,
		ruleIgnores = ruleIgnoreData,
		overrides = resolvedOverrides,
	}

	return lintRules, configContextData, globalIgnoreData, loadErrors
end

return table.freeze(lintCore)
