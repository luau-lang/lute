local internalTypes = require("./internaltypes")
local lintCore = require("./lintCore")
local pathLib = require("@std/path")
local types = require("@lint")

-- populate in initialize
local lintRules: { types.LintRule } = {}
local configData: internalTypes.GlobalRuleConfigData = {
	ruleConfigs = {},
	ruleIgnores = {},
	globals = {},
	overrides = {},
	definitions = {},
}

local worker = {}

-- load config, load rules
function worker.initialize(rulesPath: string?, noDefaults: boolean, configPath: string?, verbose: boolean)
	lintRules, configData = lintCore.initialize(configPath, noDefaults, rulesPath, verbose)
end

function worker.lintFile(file: string, autofix: boolean, verbose: boolean): ({ types.LintViolation }, boolean)
	return lintCore.lintFile(pathLib.resolve(file), lintRules, autofix, configData, verbose)
end

return table.freeze(worker)
