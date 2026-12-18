local types = require("@lint")
local parseIgnores = require("../lib/parseIgnores")
local path = require("@std/path")
local syntax = require("@std/syntax")

export type RuleConfig = {
	ignores: { string }?,
	severity: types.severity?,
	off: boolean?, -- false re-enables a rule an earlier config turned off
	options: types.RuleOptions?,
	suppressible: boolean?, -- false makes suppression comments not apply to the rule
}

export type LintConfigData = {
	name: string?, -- identifies this config in errors
	-- configs applied before this one, in order: a config table (usually from require) or a require-style path
	extends: { string | LintConfigData }?,
	rules: { types.LintRule }?, -- rule implementations, e.g. require("./rules/noFoo")
	ignores: { string }?, -- globs/paths to ignore as we walk lintee files
	globals: types.GlobalsConfig?, -- globals to pass down to all rules via context
	rulepaths: { path.Pathlike }?, -- paths to local rules to use
	ruleconfigs: {
		[string]: RuleConfig?,
	}?,
}

export type LintConfigOverride = {
	paths: { string },
	overrides: { LintConfigOverride }?, -- apply only to files that also match this override's paths
} & LintConfigData

export type LintConfigOverrides = { LintConfigOverride }

export type ResolvedFileConfig = RuleConfigData & {
	ignoreData: parseIgnores.GitignoreData?,
	rules: { types.LintRule },
	-- every rule that applies to the file by name, including rules that are off
	definitions: RuleDefinitions,
}

export type ResolvedOverride = RuleConfigData & {
	ignoreData: parseIgnores.GitignoreData?,
	-- directory that paths and within are relative to
	location: string,
	paths: { parseIgnores.Glob },
	-- paths of every enclosing override; the file must match one glob from each
	within: { { parseIgnores.Glob } },
	rules: { types.LintRule },
}

export type LintConfig = LintConfigData & { overrides: LintConfigOverrides? }

-- Loads the rules at a rulepaths entry in a stable order, each with the file it was loaded from
export type RuleLoader = (path: string) -> { { rule: types.LintRule, file: string } }

-- A config with everything it extends applied, so its list and table fields are always present.
-- Its rules include those loaded from its rulepaths.
export type ComposedConfig = {
	ignores: { string },
	globals: types.GlobalsConfig,
	ruleconfigs: { [string]: RuleConfig? },
	rules: { types.LintRule },
	overrides: { ComposedOverride },
	-- Each rule in `rules` by name, with where it was declared, to name both sides when one replaces another
	ruleSources: { [string]: { rule: types.LintRule, source: string } },
}

export type ComposedOverride = ComposedConfig & { paths: { string } }

export type RuleConfigurations = { [string]: RuleConfig }

export type RuleIgnores = { [string]: parseIgnores.GitignoreData }

export type RuleDefinitions = { [string]: types.LintRule }

export type RuleConfigData = {
	globals: types.GlobalsConfig,
	ruleConfigs: RuleConfigurations,
	ruleIgnores: RuleIgnores,
}

export type GlobalRuleConfigData = RuleConfigData & {
	overrides: { ResolvedOverride },
	-- every top-level rule by name, including rules that are off
	definitions: RuleDefinitions,
}

export type fix = {
	location: syntax.Span,
	replacement: string,
}

return {}
