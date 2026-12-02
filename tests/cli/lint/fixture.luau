local fs = require("@std/fs")
local path = require("@std/path")
local process = require("@std/process")
local system = require("@std/system")
local tableext = require("@std/tableext")
local testTypes = require("@std/test/types")
local testutil = require("../../testutil")

local lutePath = path.format(process.execPath())
local defaultRulesFolder = path.format(path.join(process.cwd(), "lute", "cli", "commands", "lint", "rules"))
local defaultRulesPaths = {
	almost_swapped = path.format(path.join(defaultRulesFolder, "almost_swapped.luau")),
	constant_table_comparison = path.format(path.join(defaultRulesFolder, "constant_table_comparison.luau")),
	divide_by_zero = path.format(path.join(defaultRulesFolder, "divide_by_zero.luau")),
	duplicate_keys = path.format(path.join(defaultRulesFolder, "duplicate_keys.luau")),
	empty_if_block = path.format(path.join(defaultRulesFolder, "empty_if_block.luau")),
	global_function_in_scope = path.format(path.join(defaultRulesFolder, "global_function_in_scope.luau")),
	no_any = path.format(path.join(defaultRulesFolder, "no_any.luau")),
	parenthesized_conditions = path.format(path.join(defaultRulesFolder, "parenthesized_conditions.luau")),
	unused_variable = path.format(path.join(defaultRulesFolder, "unused_variable.luau")),
	reassigned_parameter = path.format(path.join(defaultRulesFolder, "reassigned_parameter.luau")),
}

local LINT_RULE_MESSAGES = {
	almost_swapped = "warning[almost_swapped]: This looks like a failed attempt to swap.",
	constant_table_comparison = "warning[constant_table_comparison]: Comparing a table reference to a table literal will always evaluate to `false`.",
	divide_by_zero = "warning[divide_by_zero]: Dividing by zero will always result in NaN, consider using `math.nan` instead.",
	duplicate_keys = "warning[duplicate_keys]: Duplicate keys in table literals will result in only the last one being included.",
	empty_if_block = "warning[empty_if_block]: This `if` block is empty. Consider removing it or adding to it.",
	global_function_in_scope = "warning[global_function_in_scope]: Non-local function declaration found inside a nested scope. Use 'local function' instead, or move this to the top level.",
	no_any = "warning[no_any]: Consider using `unknown` instead of `any` as a type-safe alternative that requires narrowing before use.",
	parenthesized_conditions = "info[parenthesized_conditions]: Luau doesn't require parentheses around conditions. You can remove them for readability.",
	unused_variable = "warning[unused_variable]: This variable is unused. Prefix its name with '_' to indicate that it is intentionally unused.",
	reassigned_parameter = "warning[reassigned_parameter]: Did you mean to reassign to a function parameter?",
}

local USAGE = "Usage: lute lint [options] [paths...]"

const alwaysErrorsRule = [[
return table.freeze({
	name = "AlwaysErrors",
	lint = function(cst, sourcepath)
		error("This rule always errors")
	end,
})
]]

local LUAURC_CONTENT = [[
{
    "aliases": {
        "lint": "@std/commands/lint/types"
    }
}
]]

type lintTestParams = {
	content: string,
	expectedExitCode: number,
	returnStdErr: true?,
	rulePath: string?,
	customRuleContents: string?,
	expectedAutofixContents: string?,
	disableDefaultLints: true?,
	configContents: string?,
	extraOptions: { string }?,
	outputExpectations: { { expectedOutput: string, count: number? } }?,
}

type Mode = "parallel" | "sequential"

local executionModeArgs: { [Mode]: { string } } = {
	sequential = { "--sequential" },
	parallel = {},
}

local function new(name: string, suite: testTypes.TestSuite)
	-- Each partition needs its own files when the test runner schedules them in parallel.
	local tmpDir = path.format(path.join(system.tmpdir(), `lute-{name}-{process.pid()}`))
	local rulesDir = path.format(path.join(tmpDir, "lints"))

	local function runProcess(args: { string }, cwd: string?): process.ProcessResult
		local result = process.run(args, { cwd = cwd or path.format(tmpDir) })
		result.stdout = testutil.normalizeLineEndings(result.stdout)
		result.stderr = testutil.normalizeLineEndings(result.stderr)
		return result
	end

	local function lintTestHelper(assert: testTypes.Asserts, params: lintTestParams): string
		-- Setup
		-- Create a file that violates the rule
		local violatorPath = path.format(path.join(tmpDir, "violator.luau"))
		fs.writeStringToFile(violatorPath, params.content)

		-- Do
		local lintArgs = { lutePath, "lint" }

		if params.rulePath and params.customRuleContents then
			error("Cannot specify both rulePath and customRuleContents")
		elseif params.rulePath then
			table.insert(lintArgs, "-r")
			table.insert(lintArgs, params.rulePath)
		elseif params.customRuleContents then
			local customRulePath = path.format(path.join(tmpDir, "custom_rule.luau"))
			fs.writeStringToFile(customRulePath, params.customRuleContents)
			table.insert(lintArgs, "-r")
			table.insert(lintArgs, customRulePath)
		end

		if params.expectedAutofixContents then
			table.insert(lintArgs, "--auto-fix")
		end

		if params.disableDefaultLints then
			table.insert(lintArgs, "--no-default-lints")
		end

		-- Create a config file if specified
		if params.configContents then
			local configPath = path.format(path.join(tmpDir, ".config.luau"))
			fs.writeStringToFile(configPath, params.configContents)
			table.insert(lintArgs, "-c")
			table.insert(lintArgs, configPath)
		end

		if params.extraOptions then
			tableext.extend(lintArgs, params.extraOptions)
		end

		table.insert(lintArgs, violatorPath)

		local results: { [Mode]: process.ProcessResult } = {
			parallel = nil :: never,
			sequential = nil :: never,
		}

		for mode, args in executionModeArgs do
			local modeArgs = table.clone(lintArgs)
			tableext.extend(modeArgs, args)
			local result = runProcess(modeArgs)

			results[mode] = result

			-- Check
			assert.eq(result.exitcode, params.expectedExitCode)

			if params.expectedAutofixContents then
				local fixedContents = fs.readFileToString(violatorPath)
				assert.eq(fixedContents, params.expectedAutofixContents)
			end

			if params.outputExpectations then
				for _, expectation in params.outputExpectations do
					if expectation.count == 0 then
						assert.strNotContains(result.stdout, expectation.expectedOutput)
					else
						assert.strContains(result.stdout, expectation.expectedOutput, expectation.count)
					end
				end
			end
		end

		assert.eq(results.parallel, results.sequential)

		return if params.returnStdErr then results.parallel.stderr else results.parallel.stdout
	end

	suite:beforeAll(function()
		if fs.exists(tmpDir) then
			fs.removeDirectory(tmpDir, { recursive = true })
		end
		fs.createDirectory(tmpDir)
	end)

	suite:beforeEach(function()
		-- A test that creates rulesDir which fails won't cleanup after itself
		if fs.exists(rulesDir) then
			fs.removeDirectory(rulesDir, { recursive = true })
		end

		local modulePath = path.join(tmpDir, "module")
		if fs.exists(modulePath) then
			fs.removeDirectory(modulePath, { recursive = true })
		end
	end)

	suite:afterEach(function()
		local configPath = path.format(path.join(tmpDir, ".config.luau"))
		if fs.exists(configPath) then
			fs.remove(configPath)
		end
	end)

	suite:afterAll(function()
		fs.removeDirectory(tmpDir, { recursive = true })
	end)

	return table.freeze({
		tmpDir = tmpDir,
		rulesDir = rulesDir,
		runProcess = runProcess,
		lintTestHelper = lintTestHelper,
	})
end

return table.freeze({
	new = new,
	lutePath = lutePath,
	defaultRulesPaths = defaultRulesPaths,
	LINT_RULE_MESSAGES = LINT_RULE_MESSAGES,
	USAGE = USAGE,
	alwaysErrorsRule = alwaysErrorsRule,
	LUAURC_CONTENT = LUAURC_CONTENT,
	executionModeArgs = executionModeArgs,
})
